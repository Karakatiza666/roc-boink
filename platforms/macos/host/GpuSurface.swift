// `ui-gpu-surface` (GPU15): the surface of core `GpuDevice.surface!(name)`, an NSView whose
// layer is a CAMetalLayer (docs/design/gpu-worker-design.md 6.6). The view gives the engine
// its layer and its size in device pixels (`boink_engine_gpu_surface`): laid out, a new size
// (also a new backing scale), and gone. The GPU thread of the engine configures and presents
// the layer; this view only places it and sets its scale.
//
// Gone is sent on the next main queue turn, and only when the view is still out of a window:
// an NSStackView takes a view out and puts it back when it moves a child, and a gone surface
// frees the resources that its surface owns. The closure holds the view, so the layer lives
// until the GPU thread has let go of it.

import AppKit
import BoinkEngine
import QuartzCore

final class GpuSurface: NSView {
    /// The view that told the engine about each name: a new element of a name replaces the
    /// old one, whose later `gone` must not take the new surface with it.
    private static var owners: [String: GpuSurface] = [:]

    /// The `name` attribute.
    private(set) var name = ""
    /// The name and size last sent to the engine; nil when the engine does not know the view.
    private var sent: (name: String, width: UInt32, height: UInt32)?
    /// Whether the frame loop of the app draws on this surface.
    private(set) var ofFrameLoop = false
    /// The engine has a new layer or size of this view: an idle frame loop can run again.
    var onReport: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    required init?(coder: NSCoder) { fatal("GpuSurface is not archived") }

    override func makeBackingLayer() -> CALayer {
        #if BOINK_TEST
        let metal = CountedLayer()
        #else
        let metal = CAMetalLayer()
        #endif
        metal.isOpaque = true
        return metal
    }

    /// Without `width` and `height`: 320 by 200 points, and a stack may stretch or squeeze it.
    override var intrinsicContentSize: NSSize { NSSize(width: 320, height: 200) }

    #if BOINK_TEST
    /// The view of the surface `name`, for the steps `drawables` and `capture`.
    static func named(_ name: String) -> GpuSurface? { owners[name] }
    #endif

    func setName(_ value: String) {
        if value == name { return }
        drop()
        name = value
        report()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            report()
        } else {
            DispatchQueue.main.async { if self.window == nil { self.drop() } }
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        report()
    }

    override func layout() {
        super.layout()
        report()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        report()
    }

    /// Tell the engine the layer and its size in device pixels, when it is new or has changed.
    private func report() {
        guard let window, let layer, !name.isEmpty else { return }
        layer.contentsScale = window.backingScaleFactor
        let size = convertToBacking(bounds).size
        let width = UInt32(max(0, size.width.rounded())), height = UInt32(max(0, size.height.rounded()))
        if width == 0 || height == 0 { return }
        if let sent, sent.width == width, sent.height == height, GpuSurface.owners[name] === self { return }
        var what: UInt32 = 1
        if sent == nil || GpuSurface.owners[name] !== self {
            // Another element of this name goes first, so that the engine lets go of its layer.
            if let old = GpuSurface.owners[name], old !== self { old.drop() }
            what = 0
        }
        GpuSurface.owners[name] = self
        sent = (name, width, height)
        send(name, Unmanaged.passUnretained(layer).toOpaque(), width, height, what)
        onReport?()
    }

    /// Tell the engine where each surface is in the window, for the input of the frame loop. Before each
    /// frame, because a view gets no call when a scroll view around it moves.
    static func reportPlaces(_ host: Host) {
        guard let content = host.window.contentView else { return }
        for (name, view) in owners where view.window === host.window {
            let r = content.convert(view.bounds, from: view)
            let top = content.isFlipped ? r.minY : content.bounds.height - r.maxY
            var name = name
            view.ofFrameLoop = name.withUTF8 {
                boink_engine_surface_place($0.baseAddress, $0.count, Float(r.minX), Float(top), Float(r.width), Float(r.height)) == 1
            }
        }
    }

    /// The surface goes: returns when the GPU thread has let go of the layer.
    private func drop() {
        guard let sent else { return }
        self.sent = nil
        if GpuSurface.owners[sent.name] !== self { return }
        GpuSurface.owners[sent.name] = nil
        send(sent.name, nil, 0, 0, 2)
    }

    private func send(_ name: String, _ layer: UnsafeMutableRawPointer?, _ width: UInt32, _ height: UInt32, _ what: UInt32) {
        let bytes = Array(name.utf8)
        bytes.withUnsafeBufferPointer { boink_engine_gpu_surface($0.baseAddress, $0.count, layer, width, height, what) }
    }
}

#if BOINK_TEST
/// A layer that counts the pictures: `taken`, the drawables that the GPU thread took, and `shown`, those
/// that the system had on the display.
final class CountedLayer: CAMetalLayer {
    private let lock = NSLock()
    private var taken = 0
    private var shown = 0

    var counts: (taken: Int, shown: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (taken, shown)
    }

    override func nextDrawable() -> CAMetalDrawable? {
        guard let drawable = super.nextDrawable() else { return nil }
        lock.lock()
        taken += 1
        lock.unlock()
        drawable.addPresentedHandler { [weak self] done in
            // 0: it was dropped.
            guard let self, done.presentedTime > 0 else { return }
            self.lock.lock()
            self.shown += 1
            self.lock.unlock()
        }
        return drawable
    }
}
#endif
