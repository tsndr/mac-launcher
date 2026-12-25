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
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .lineLimit(1)
                        .frame(minWidth: 88)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(isRecording ? .accentColor : nil)
                .fixedSize()

                if combo != .defaultCombo {
                    Button("Reset") {
                        stopRecording()
                        validationMessage = nil
                        onSelectCombo(.defaultCombo)
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
                }
            }
            .fixedSize()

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
