// The print panel and PDF of core `Print` (design 0010, `Io` kinds 186 and 187). Both answer
// in a later turn of the main thread (`desktopDone`): the panel is a sheet on the window, so no
// engine call waits in a run loop of its own.

import AppKit

/// Show the print panel for the whole page of the key window (of the main window when the key
/// window is not a page of the app): 0, the answer comes when the panel closes.
func printWindow(_ id: UInt32) -> UInt32 {
    DispatchQueue.main.async {
        guard let host = (NSApp.delegate as? AppDelegate)?.host else { return }
        let page = host.windowPages.first { $0.window === NSApp.keyWindow } ?? host.main
        // The document view, not the window's content: also what is scrolled out of sight.
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .fit
        info.isVerticallyCentered = false
        let answer = PrintAnswer(id)
        openPrints.append(answer)
        NSPrintOperation(view: page.document, printInfo: info).runModal(
            for: page.window, delegate: answer,
            didRun: #selector(PrintAnswer.printOperationDidRun(_:success:contextInfo:)), contextInfo: nil)
    }
    return 0
}

/// The PDF of the element with the id `elementId`: 4 when no element has it, else 0 and the
/// bytes later.
func pdfOfElement(_ id: UInt32, _ elementId: String) -> UInt32 {
    guard let host = (NSApp.delegate as? AppDelegate)?.host, let view = host.view(withId: elementId) else { return 4 }
    // The layout of the turn that asked may not have run yet.
    view.window?.layoutIfNeeded()
    let bytes = [UInt8](view.dataWithPDF(inside: view.bounds))
    DispatchQueue.main.async { host.desktopDone(id, 200, bytes: bytes) }
    return 0
}

/// The prints whose panel is open: a print operation does not keep its delegate.
private var openPrints: [PrintAnswer] = []

private final class PrintAnswer: NSObject {
    private let id: UInt32

    init(_ id: UInt32) { self.id = id }

    /// `success` is false when the user closed the panel, and when the job failed.
    @objc func printOperationDidRun(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        openPrints.removeAll { $0 === self }
        let id = id
        DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.host?.desktopDone(id, success ? 200 : 7, "") }
    }
}

extension Host {
    /// The view of the first element, in the tree's order, whose `id` attribute is `elementId`.
    func view(withId elementId: String) -> NSView? {
        var found: NSView?
        root.walk { node in
            if found == nil, node.attrs["id"] == elementId { found = node.view }
        }
        return found
    }
}
