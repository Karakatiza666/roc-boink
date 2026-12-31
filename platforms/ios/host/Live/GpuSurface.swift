// The element `gpu-surface` (core `GpuDevice.surface!`; docs/design/gpu-worker-design.md 6.6): a UIView whose layer is a CAMetalLayer. The
// GPU thread of the engine configures and presents the layer, and this view only places it. Metal draws nothing for a hidden app, so its
// layers go back at that moment, and the engine keeps the pictures for the layers of the return. The macOS twin is GpuSurface.swift.
import QuartzCore
import SwiftUI
import UIKit

/// Without `width` it fills the width, without `height` it is 200 points high (`Sizes` of Controls.swift has the sizes of the element).
struct GpuSurfaceBox: View {
    let node: NodeModel
    let fillsHeight: Bool

    var body: some View {
        GpuSurface(name: node.attrs["name"] ?? "")
            // It grows only at a side that touches the edge of the safe area. The box of the element keeps its size.
            .ignoresSafeArea(.container, edges: LiveApp.fullscreen ? .all : [])
            .frame(minWidth: 0, maxWidth: .infinity)
            .frame(height: node.attrs["height"] == nil && !fillsHeight ? 200 : nil)
    }
}

private struct GpuSurface: UIViewRepresentable {
    let name: String

    func makeUIView(context: Context) -> GpuSurfaceView {
        let view = GpuSurfaceView(frame: .zero)
        view.setName(name)
        return view
    }

    func updateUIView(_ view: GpuSurfaceView, context: Context) { view.setName(name) }

    static func dismantleUIView(_ view: GpuSurfaceView, coordinator: ()) { view.drop() }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: GpuSurfaceView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 200))
    }
}

final class GpuSurfaceView: UIView {
    /// The view of each name. A new view of a name replaces the old one, whose later `drop` must not take the surface with it.
    private static var owners: [String: GpuSurfaceView] = [:]
    /// The app is hidden: no view has a layer in the engine.
    private static var away = false

    private var name = ""
    /// The size in pixels of the layer that the engine has, nil when it has none.
    private var sent: (width: UInt32, height: UInt32)?
    /// The frame loop of the app draws on this surface.
    private(set) var ofFrameLoop = false

    override class var layerClass: AnyClass { CountedLayer.self }

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.isOpaque = true
        isMultipleTouchEnabled = true
        isAccessibilityElement = true
        accessibilityTraits = .image
    }

    required init?(coder: NSCoder) { fatalError("GpuSurfaceView is not archived") }

    /// For Probe.swift.
    static var all: [String: GpuSurfaceView] { owners }
    var pictures: (taken: Int, shown: Int) { (layer as? CountedLayer)?.counts ?? (0, 0) }

    func setName(_ value: String) {
        if value == name { return }
        drop()
        name = value
        report()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        report()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // A view that only moves in the tree comes back in the same turn of the main queue.
        if window != nil { report() } else { DispatchQueue.main.async { if self.window == nil { self.drop() } } }
    }

    /// A finger on the game does not scroll the page, and does not start its Back gesture.
    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool { !ofFrameLoop }

    /// Gives the engine the layer and its size, when it is new or has changed.
    private func report() {
        guard let window, !name.isEmpty, !GpuSurfaceView.away else { return }
        let scale = window.screen.nativeScale
        layer.contentsScale = scale
        let width = UInt32(max(0, bounds.width * scale).rounded()), height = UInt32(max(0, bounds.height * scale).rounded())
        if width == 0 || height == 0 { return }
        let mine = GpuSurfaceView.owners[name] === self
        if mine, let sent, sent.width == width, sent.height == height { return }
        let what: UInt32 = mine && sent != nil ? 1 : 0
        if !mine, let old = GpuSurfaceView.owners[name] {
            // Another view of this name: the engine lets go of its layer and keeps the surface.
            old.sent = nil
            old.ofFrameLoop = false
            send(name, nil, 0, 0, 0)
        }
        GpuSurfaceView.owners[name] = self
        sent = (width, height)
        send(name, Unmanaged.passUnretained(layer).toOpaque(), width, height, what)
        LiveHost.shared.surfaceCame()
    }

    /// The element goes. Returns when the GPU thread has let go of the layer.
    func drop() {
        sent = nil
        ofFrameLoop = false
        // The name that the engine knows: `name` can be a newer one.
        guard let known = GpuSurfaceView.owners.first(where: { $0.value === self })?.key else { return }
        GpuSurfaceView.owners[known] = nil
        send(known, nil, 0, 0, 2)
    }

    /// The app is hidden, or comes back. The engine keeps each surface and its picture.
    static func windows(away: Bool) {
        if away == self.away { return }
        self.away = away
        for (name, view) in owners {
            if away {
                view.sent = nil
                view.send(name, nil, 0, 0, 0)
            } else {
                view.report()
            }
        }
    }

    /// Tells the engine where each surface is in its window, for the input of the frame loop. Before each frame, because a view gets no
    /// call when a scroll view around it moves.
    static func reportPlaces() {
        for (name, view) in owners where view.window != nil {
            let r = view.convert(view.bounds, to: nil)
            view.ofFrameLoop = Bytes.with(name) {
                boink_engine_surface_place($0, $1, Float(r.minX), Float(r.minY), Float(r.width), Float(r.height)) == 1
            }
        }
    }

    private func send(_ name: String, _ layer: UnsafeMutableRawPointer?, _ width: UInt32, _ height: UInt32, _ what: UInt32) {
        Bytes.with(name) { boink_engine_gpu_surface($0, $1, layer, width, height, what) }
    }
}

/// Under the probe it counts the pictures: `taken`, the drawables that the GPU thread took, and `shown`, those that the system presented
/// (0 in the simulator, whose Metal does not tell it).
final class CountedLayer: CAMetalLayer {
    private let lock = NSLock()
    private var taken = 0
    private var shown = 0

    var counts: (taken: Int, shown: Int) { lock.withLock { (taken, shown) } }

    override func nextDrawable() -> CAMetalDrawable? {
        let drawable = super.nextDrawable()
        guard Probe.asked, let drawable else { return drawable }
        lock.withLock { taken += 1 }
        #if !targetEnvironment(simulator)
        drawable.addPresentedHandler { [weak self] _ in
            guard let self else { return }
            self.lock.withLock { self.shown += 1 }
        }
        #endif
        return drawable
    }
}
