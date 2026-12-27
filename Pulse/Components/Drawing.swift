import AppKit
import SwiftUI

/// Core Graphics drawing in a view of its own. SwiftUI's `Canvas` renders
/// through Metal, which costs a menu bar app tens of megabytes of graphics
/// memory for a few lines.
struct Drawing: NSViewRepresentable {
    /// Origin at the top left. Called with the view's appearance in effect.
    let draw: (CGContext, CGSize) -> Void

    func makeNSView(context: Context) -> DrawingView { DrawingView() }

    func updateNSView(_ view: DrawingView, context: Context) {
        view.drawing = draw
        view.needsDisplay = true
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: DrawingView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

final class DrawingView: NSView {
    var drawing: ((CGContext, CGSize) -> Void)?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        drawing?(context, bounds.size)
    }
}
