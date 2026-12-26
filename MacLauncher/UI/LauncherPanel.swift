import AppKit
import Carbon.HIToolbox
import SwiftUI

@MainActor
final class LauncherPanel: NSPanel, NSWindowDelegate {
    private enum Chrome {
        static let cornerRadius: CGFloat = 24
        static let horizontalPadding: CGFloat = 32
        static let topPadding: CGFloat = 24
        static let bottomPadding: CGFloat = 44
    }

    private let containerView = NSView()
    private let glassView = NSGlassEffectView()
    private let hostingView: NSHostingView<LauncherView>
    private var currentContentHeight: CGFloat = LauncherViewModel.Layout.searchBarHeight

    var onDismissed: (() -> Void)?
    var onRevealInFinder: (() -> Void)?
    var onTrashApp: (() -> Bool)?
    var onQuitSelectedApp: (() -> Bool)?
    var onQuit: (() -> Void)?

    init(viewModel: LauncherViewModel, iconCache: IconCache) {
        let initialSize = Self.panelSize(forContentHeight: LauncherViewModel.Layout.searchBarHeight)
        self.hostingView = NSHostingView(rootView: LauncherView(viewModel: viewModel, iconCache: iconCache))
        self.hostingView.sizingOptions = []

        super.init(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        // Disable WindowServer's rectangular shadow/rim; NSGlassEffectView renders its own rounded Liquid Glass shadow.
        hasShadow = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        delegate = self

        containerView.wantsLayer = true
        containerView.layer?.backgroundColor = NSColor.clear.cgColor

        glassView.style = .regular
        glassView.cornerRadius = Chrome.cornerRadius
        glassView.translatesAutoresizingMaskIntoConstraints = false

        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.layer?.cornerRadius = Chrome.cornerRadius
        hostingView.layer?.masksToBounds = true
        hostingView.autoresizingMask = [.width, .height]
        glassView.contentView = hostingView

        containerView.addSubview(glassView)
        NSLayoutConstraint.activate([
            glassView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: Chrome.horizontalPadding),
            glassView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -Chrome.horizontalPadding),
            glassView.topAnchor.constraint(equalTo: containerView.topAnchor, constant: Chrome.topPadding),
            glassView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor, constant: -Chrome.bottomPadding)
        ])

        contentView = containerView
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        hidePanel()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad])

        if flags == .command {
            if Int(event.keyCode) == kVK_Return || Int(event.keyCode) == kVK_ANSI_KeypadEnter {
                onRevealInFinder?()
                return true
            }
            if Int(event.keyCode) == kVK_Delete, onTrashApp?() == true {
                return true
            }

            switch event.charactersIgnoringModifiers?.lowercased() {
            case "q":
                _ = onQuitSelectedApp?()
                return true
            case "v":
                return sendEditAction(#selector(NSText.paste(_:)))
            case "c":
                return sendEditAction(#selector(NSText.copy(_:)))
            case "x":
                return sendEditAction(#selector(NSText.cut(_:)))
            case "a":
                return sendEditAction(#selector(NSText.selectAll(_:)))
            case "z":
                return sendEditAction(Selector(("undo:")))
            default:
                break
            }
        } else if flags == [.command, .shift] {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "q":
                onQuit?()
                return true
            case "z":
                return sendEditAction(Selector(("redo:")))
            default:
                break
            }
        }

        return super.performKeyEquivalent(with: event)
    }

    private func sendEditAction(_ action: Selector) -> Bool {
        if let responder = firstResponder, responder.tryToPerform(action, with: self) {
            return true
        }
        if action == Selector(("undo:")), let undoManager = firstResponder?.undoManager, undoManager.canUndo {
            undoManager.undo()
            return true
        }
        if action == Selector(("redo:")), let undoManager = firstResponder?.undoManager, undoManager.canRedo {
            undoManager.redo()
            return true
        }
        return NSApp.sendAction(action, to: nil, from: self)
    }

    func showCenteredOnActiveScreen() {
        let screen = activeScreen()
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = Self.panelSize(forContentHeight: currentContentHeight)

        let originX = round(visibleFrame.midX - size.width / 2.0)
        let visibleGlassTopY = round(visibleFrame.maxY - visibleFrame.height * 0.22)
        let panelTopY = visibleGlassTopY + Chrome.topPadding
        let originY = panelTopY - size.height

        setFrame(NSRect(x: originX, y: originY, width: size.width, height: size.height), display: true)
        orderFrontRegardless()
        makeKey()
    }

    func hidePanel() {
        guard isVisible else { return }
        orderOut(nil)
        onDismissed?()
    }

    func updateHeight(_ newContentHeight: CGFloat) {
        let targetContentHeight = max(LauncherViewModel.Layout.searchBarHeight, round(newContentHeight))
        guard abs(targetContentHeight - currentContentHeight) > 0.5 else { return }

        let oldFrame = frame
        let newSize = Self.panelSize(forContentHeight: targetContentHeight)
        let newOriginY = oldFrame.maxY - newSize.height
        currentContentHeight = targetContentHeight

        let updatedFrame = NSRect(
            x: oldFrame.origin.x,
            y: newOriginY,
            width: newSize.width,
            height: newSize.height
        )
        setFrame(updatedFrame, display: true, animate: false)
    }

    func windowDidResignKey(_ notification: Notification) {
        hidePanel()
    }

    private static func panelSize(forContentHeight contentHeight: CGFloat) -> NSSize {
        NSSize(
            width: LauncherViewModel.Layout.panelWidth + Chrome.horizontalPadding * 2,
            height: contentHeight + Chrome.topPadding + Chrome.bottomPadding
        )
    }

    private func activeScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouseLocation) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }
}
