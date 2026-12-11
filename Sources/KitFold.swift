// KitFold.swift
// Rows that belong to a switch: shown while the switch is on, folded away while it
// is off. Every such group in the app uses this one part, so each folds with the
// same motion and none is half wired (a governed row left outside the fold).
// How to use it: docs/dev/design-kit.md, "Folds".

import SwiftUI

/// The rows a switch governs. Put every row whose meaning depends on the switch
/// inside, and nothing else.
///
/// The fold animates its own rows. The rows below it move with the same motion only
/// when the card that holds them carries `.foldMotion(...)` over the same states.
struct KitFold<Content: View>: View {
    let open: Bool
    @ViewBuilder let content: () -> Content

    init(_ open: Bool, @ViewBuilder content: @escaping () -> Content) {
        self.open = open
        self.content = content
    }

    var body: some View {
        VStack(spacing: 0) {
            if open {
                VStack(spacing: 0, content: content).transition(Motion.arrive)
            }
        }
        // the rows fade inside the card's edge instead of drawing over the row below
        .clipped()
    }
}

extension View {
    /// Moves everything in this container with a fold's motion when any of the given
    /// fold states changes, so rows under a fold slide instead of jumping.
    func foldMotion(_ states: [Bool]) -> some View {
        animation(Motion.slow, value: states)
    }
}
