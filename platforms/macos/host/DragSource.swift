// `<drag-source>` (design 0010 3.5): the user drags the file of the handle in `file` out of the
// app. The element is a box around one child that takes the pointer, so the drag starts over
// the child too and the child gets no clicks. It sends `dragged` when the drop ended in another
// place; a drag that the user cancels, or that no place takes, sends nothing.

import AppKit
import BoinkEngine

/// How far the pointer moves with the button down before it is a drag, in points.
private let dragSlop: Double = 3

/// The `ui-drag-source` view.
final class DragSourceView: Surface, NSDraggingSource {
    weak var host: Host?
    /// The press that can become a drag; nil while none.
    private var press: NSEvent?

    override init() {
        super.init()
        insets = [0, 0, 0, 0]
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // The child does not get the pointer: a text field would keep the drag for itself.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) { press = event }
    override func mouseUp(with event: NSEvent) { press = nil }

    override func mouseDragged(with event: NSEvent) {
        guard let down = press else { return }
        let dx = Double(event.locationInWindow.x - down.locationInWindow.x)
        let dy = Double(event.locationInWindow.y - down.locationInWindow.y)
        if dx * dx + dy * dy < dragSlop * dragSlop { return }
        press = nil
        guard let url = fileURL() else { return }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(bounds, contents: picture())
        beginDraggingSession(with: [item], event: down, source: self)
    }

    /// The URL of the file of `file`; nil when the handle is gone.
    private func fileURL() -> URL? {
        guard let n = host?.byView[ObjectIdentifier(self)], let id = UInt32(n.attrs["file"] ?? "") else { return nil }
        var len = 0
        guard let p = boink_engine_file_path(id, &len) else { return nil }
        return URL(fileURLWithPath: String(decoding: UnsafeBufferPointer(start: p, count: len), as: UTF8.self))
    }

    /// The element as drawn now, which follows the pointer.
    private func picture() -> NSImage? {
        guard let bitmap = bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        cacheDisplay(in: bounds, to: bitmap)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(bitmap)
        return image
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if operation.isEmpty { return }
        sendDragged()
    }

    private func sendDragged() {
        guard let host else { return }
        if host.applying {
            DispatchQueue.main.async { self.sendDragged() }
            return
        }
        // Unmounted during the drag: no node.
        guard let n = host.byView[ObjectIdentifier(self)] else { return }
        host.dispatch("dragged", at: n)
    }
}

extension Host {
    func makeDragSource() -> NSView {
        let view = DragSourceView()
        view.host = self
        return view
    }
}
