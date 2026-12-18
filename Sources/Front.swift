// Front.swift
// Coming to the front: the one way this app puts a window on screen or takes
// the keyboard from another app. A test or snapshot run does neither, so the
// suite can run while someone is working and nothing appears on their screen.

import AppKit

enum Front {
    /// True in a run that checks or draws something and exits (--probe-…, --drive-…, --snapshot…).
    static let quiet = CommandLine.arguments.dropFirst().contains {
        $0.hasPrefix("--probe-") || $0.hasPrefix("--drive-") || $0.hasPrefix("--snapshot")
    }

    /// Makes this the app in front, as a click on its window would.
    static func activate() {
        if !quiet { NSApp.activate(ignoringOtherApps: true) }
    }

    /// Orders a window to the front. In a quiet run the window is open, laid out and takes keys as usual,
    /// and is see-through, so a test can use it and nobody sees it.
    static func show(_ w: NSWindow) {
        if quiet {
            w.alphaValue = 0
            w.ignoresMouseEvents = true
        }
        w.orderFrontRegardless()
    }

    /// The windows a person could see now. A quiet run keeps this empty.
    static var seen: [NSWindow] { NSApp.windows.filter { $0.isVisible && $0.alphaValue > 0 } }
}

/// The question a row button asks before an action that is easy to regret.
enum RowConfirm {
    /// The word on the button that goes ahead. A button already named Cancel would put two
    /// Cancels side by side, so it reads Continue.
    static func verb(_ label: String) -> String {
        label.caseInsensitiveCompare("Cancel") == .orderedSame ? "Continue" : label
    }

    /// True when the owner chose to go ahead.
    static func ask(_ question: String, verb label: String) -> Bool {
        let a = NSAlert()
        a.messageText = question
        a.alertStyle = .warning
        a.addButton(withTitle: verb(label))
        a.addButton(withTitle: "Cancel")
        Front.activate()
        return a.runModal() == .alertFirstButtonReturn
    }
}
