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
    /// The word on the button that goes ahead. A button already named Cancel, OK or Close would put
    /// two of the same side by side or say nothing, so it reads Continue.
    static func verb(_ label: String) -> String { KitConfirm.safeVerb(label) }

    /// Asks, and runs `then` once only if the owner chose to go ahead. The sheet answers later, so
    /// nothing after the call may assume an answer.
    static func ask(_ question: String, verb label: String, then: @escaping () -> Void) {
        let words = KitConfirm.split(question)
        let go = verb(label)
        KitConfirm.ask(words.title, words.detail, verb: go, destructive: KitConfirm.deletes(verb: go, question: question), then: then)
    }
}
