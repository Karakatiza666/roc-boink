// What a drawn control asks of the host of the app (Live/Host.swift). The replay app sets no host: its controls draw and do nothing.
import SwiftUI

/// The calls of the views into the session. Each one is on the main thread, between turns; the host checks the node again.
@MainActor protocol RenderHost: AnyObject {
    /// The user event `name` on `node`: the nearest node with a handler of it gets `data` (`input` of a text field: its text;
    /// `change` of a checkbox: "true" or "false"; `change` of a picker: the title of the choice).
    func event(_ node: NodeKey, _ name: String, _ data: String)
    /// A press of a button: its `click`, then the `submit` of the nearest `form` when the button has `submit`.
    func press(_ node: NodeKey)
    /// A text field took or lost the focus (the pin of a row of a lazy list).
    func focused(_ node: NodeKey, _ has: Bool)
    /// The lazy list `list` shows the places [first, end) (from the layout).
    func lazyView(_ list: NodeKey, first: Int, end: Int)
    /// The view ran the scroll that the app asked for (`NodeModel.scroll`).
    func scrolled(_ list: NodeKey)
    /// NV11: a tap on tab `k` of the tab bar.
    func selectTab(_ k: Int)
    /// O5: the Back of the bar of `screen`.
    func back(_ screen: NodeKey)
    /// M2, M3: the user closes the sheet or the cover that starts at `screen`. False when a leave guard holds it: the modal stays.
    @discardableResult func closeModal(_ screen: NodeKey) -> Bool
    /// The long-press menu of the Back: `count` entries back in one navigation, while `top` is still the screen on top (O5).
    func backMenu(_ top: NodeKey, count: Int)
    /// What a Back does now (boink_engine_nav_back): 0 nothing is under the top, 1 one entry back is free, 2 a leave guard holds it.
    /// Observable: the container reads it after each turn.
    var backState: UInt32 { get }
    /// NV12, O6: a container (Navigation.swift) shows screens. From the first one, an exit `screen` waits for `screenEnded`.
    func containerCame()
    /// The container went. With none left, each screen that waits gets its `left` now.
    func containerGone()
    /// O6: the transition that takes the leaving `screen` away ended.
    func screenEnded(_ screen: NodeKey)
    /// GP4 (A1): the dialog that shows, or nil. Observable: the alert (Dialog.swift) follows it.
    var dialog: NodeModel? { get }
    /// GP4 (A2): a Back while a dialog shows is its `close`. True when one showed.
    @discardableResult func dialogBack() -> Bool
    /// The view of a `gpu-surface` (Live/GpuSurface.swift). `fillsHeight`: without a height of its own it takes the room.
    func gpuSurface(_ node: NodeModel, fillsHeight: Bool) -> AnyView
    /// The mark of an element that a game reaches (Live/Devices.swift), or nil. The answer is the same for the life of the node.
    func mark(_ node: NodeModel) -> AnyView?
    /// The element with the focus that the game moves. Observable.
    var ring: NodeKey? { get }
}

/// A scroll that the app asked for (`ctx.scroll_to!`): the place in the lazy list and the alignment word (`start`, `center`, `end`, `nearest`).
struct LazyScroll: Equatable {
    let place: Int
    let align: String
    /// A new request for the same place is another request.
    let serial: Int
}

/// A `ctx.scroll_to!` in a `scroll`: the element to bring into view and the alignment word.
struct Reveal: Equatable {
    let target: NodeKey
    let align: String
    /// A new request for the same element is another request.
    let serial: Int
}

enum Render {
    /// The host of the controls; nil in the replay app.
    @MainActor static weak var host: RenderHost?
}
