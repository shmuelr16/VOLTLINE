import MetalKit
import SwiftUI

/// Hosts the MTKView that the Metal renderer draws into.
struct MetalView: NSViewRepresentable {
    let model: AppModel

    func makeNSView(context: Context) -> MTKView {
        let view = GameMTKView()
        view.device = MTLCreateSystemDefaultDevice()
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .invalid
        view.framebufferOnly = true
        view.autoResizeDrawable = false
        view.drawableScale = CGFloat(model.settings.graphics.renderScale)
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.preferredFramesPerSecond = 60
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        if let device = view.device, let r = Renderer(device: device) {
            context.coordinator.renderer = r
            view.delegate = r
            model.attach(view: view, renderer: r)
        } else {
            NSLog("VOLTLINE: Metal renderer unavailable")
        }
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var renderer: Renderer?
    }
}

/// MTKView that accepts first responder (so key presses never beep) and renders its 3D layer at a
/// preset-dependent fraction of the Retina resolution; the system scales it up to the window.
final class GameMTKView: MTKView {
    var drawableScale: CGFloat = 0.5 {
        didSet { if drawableScale != oldValue { updateDrawableSize() } }
    }

    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {}
    override func keyUp(with event: NSEvent) {}

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
        window?.acceptsMouseMovedEvents = true
        updateDrawableSize()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateDrawableSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }

    private func updateDrawableSize() {
        let backing = window?.backingScaleFactor ?? 2
        let w = max(64, (bounds.width * backing * drawableScale).rounded())
        let h = max(64, (bounds.height * backing * drawableScale).rounded())
        let size = CGSize(width: w, height: h)
        if drawableSize != size { drawableSize = size }
    }
}
