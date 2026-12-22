// The native containers of the stack form (docs/MOBILE_NAVIGATION_DESIGN.md 3.3, 4.6, 6.4, 8.9): UIKit's navigation controller for
// each group of screens (the stack, and the stack in each sheet or cover, M1), with its bar, its Back swipe and its Back menu; sheets
// and covers presented by UIKit. The router owns the stack (O1): the container only follows the tree, and each Back, close and tab tap
// of the user goes to the router through the host. The rules with no UIKit are in Core/Container.swift and Core/Nav.swift. The
// Android twin is Navigation.kt. The tabs (TabsView) are in Stack.swift.
import Observation
import SwiftUI
import UIKit

/// The screens of a `stack` as the tree has them now.
@MainActor enum StackTree {
    /// O1: the `screen` children that do not leave, in order.
    static func live(_ stack: NodeModel) -> [NodeModel] { stack.kids.filter { $0.tag == Screens.screenTag && !$0.leaving } }

    /// NV8: `push`, `sheet`, `half-sheet` or `cover` (the attribute `present`).
    static func present(_ n: NodeModel) -> String {
        let p = n.attrs[Screens.presentAttr] ?? ""
        return Screens.modals.contains(p) ? p : Screens.push
    }

    /// M1: the stack, then one group for each sheet or cover.
    static func groups(_ stack: NodeModel) -> [[NodeModel]] { Screens.cut(live(stack), present) }
}

/// The stack containers that show now: the probe of the live app reads them.
@MainActor enum Navigation {
    private static var all: [Weak] = []

    private final class Weak {
        weak var c: StackController?
        init(_ c: StackController) { self.c = c }
    }

    static var stacks: [StackController] { all.compactMap(\.c) }
    static func add(_ c: StackController) { all = all.filter { $0.c != nil } + [Weak(c)] }
    static func remove(_ c: StackController) { all = all.filter { $0.c != nil && $0.c !== c } }
}

/// `stack` in SwiftUI: its StackController.
struct StackContainer: UIViewControllerRepresentable {
    let node: NodeModel
    let palette: PaletteColors

    func makeUIViewController(context: Context) -> StackController { StackController(stack: node, palette: palette) }

    func updateUIViewController(_ c: StackController, context: Context) {
        c.palette = palette
        c.sync()
    }

    static func dismantleUIViewController(_ c: StackController, coordinator: ()) { c.close() }
}

/// The owner of one `stack`: the navigation controller of its first group, and the sheets and covers that it presents, one over the
/// other. It makes them equal to the tree after each change, never during a transition (3.3: compare with the tree at its end).
@MainActor final class StackController: UIViewController {
    let stack: NodeModel
    var palette: PaletteColors {
        didSet { for c in screens.values { c.palette = palette } }
    }
    let root: GroupController
    /// The presented groups, in order: modals[i] shows the group i + 1 of the tree.
    private(set) var modals: [GroupController] = []
    /// The controller of each screen that a group shows or showed, and the order in which they came.
    private var screens: [NodeKey: ScreenController] = [:]
    private var made: [NodeKey] = []
    /// Presentations and dismissals that run now.
    private var moving = 0
    private var attached = false
    private var closed = false

    init(stack: NodeModel, palette: PaletteColors) {
        self.stack = stack
        self.palette = palette
        root = GroupController(kind: Screens.push)
        super.init(nibName: nil, bundle: nil)
        root.owner = self
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(root)
        root.view.frame = view.bounds
        root.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(root.view)
        root.didMove(toParent: self)
        // O6: from now an exit `screen` waits for the end of its transition here.
        Render.host?.containerCame()
        attached = true
        Navigation.add(self)
        watch()
        sync()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // A sheet waits for a window to be presented from.
        sync()
    }

    /// The container goes: each screen that waits for it gets its `left` now (Animator.detach).
    func close() {
        guard !closed else { return }
        closed = true
        Navigation.remove(self)
        if attached { Render.host?.containerGone() }
        attached = false
    }

    /// Sync again after each change of the screens of the tree or of the state of the Back.
    private func watch() {
        guard !closed else { return }
        withObservationTracking {
            _ = StackTree.groups(stack).map { $0.map(\.key) }
            _ = Render.host?.backState
        } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.watch(); self?.sync() } }
        }
    }

    /// After a transition: compare with the tree again.
    func later() { DispatchQueue.main.async { MainActor.assumeIsolated { self.sync() } } }

    /// A transition of a group, a presentation or a dismissal runs.
    var busy: Bool { moving > 0 || Alerts.moving || root.transitionCoordinator != nil || modals.contains { $0.transitionCoordinator != nil } }

    /// Makes the container equal to the tree: the stack first, then the sheets and covers. One step that animates at a time; the end
    /// of its transition calls `later`.
    func sync() {
        guard isViewLoaded, !closed, !busy else { return }
        let want = StackTree.groups(stack)
        if root.showScreens((want.first ?? []).map(controller)) { return }
        let wantModals = Array(want.dropFirst())
        // A sheet or a cover whose first screen is not the one of the tree goes, with all above it.
        if let i = modals.indices.first(where: { $0 >= wantModals.count || modals[$0].firstKey != wantModals[$0].first?.key }) {
            dismissModals(from: i)
            return
        }
        for (i, g) in modals.enumerated() where g.showScreens(wantModals[i].map(controller)) { return }
        if modals.count < wantModals.count {
            presentModal(wantModals[modals.count])
            return
        }
        settle()
    }

    private func controller(_ n: NodeModel) -> ScreenController {
        if let c = screens[n.key] { return c }
        let c = ScreenController(node: n, palette: palette)
        screens[n.key] = c
        made.append(n.key)
        return c
    }

    /// Nothing moves: O6 for each screen that no group shows now, and the guard of the top sheet (4.6: a held close keeps it).
    private func settle() {
        let wanted = root.keys + modals.flatMap(\.keys)
        for k in Container.ended(shown: made, wanted: wanted) {
            screens[k] = nil
            Render.host?.screenEnded(k)
        }
        made = made.filter { screens[$0] != nil }
        let held = Render.host?.backState == 2
        for m in modals { m.isModalInPresentation = held }
        // GP4: the alert of a dialog comes after the screens, over all.
        Alerts.later()
    }

    private func presentModal(_ group: [NodeModel]) {
        let from: UIViewController = modals.last ?? root
        // GP4: an alert over the stack goes first; its end syncs again.
        if from.presentedViewController is UIAlertController {
            Alerts.yield()
            return
        }
        // A stack that is not in a window (a tab that does not show) presents when it shows again (viewDidAppear).
        guard from.viewIfLoaded?.window != nil, from.presentedViewController == nil else { return }
        let present = StackTree.present(group[0])
        let m = GroupController(kind: present)
        m.owner = self
        _ = m.showScreens(group.map(controller))
        if present == "cover" {
            m.modalPresentationStyle = .fullScreen
        } else {
            m.modalPresentationStyle = .pageSheet
            if let sheet = m.sheetPresentationController {
                // A half sheet opens at half the height; the user can drag it to the full height (4.6).
                sheet.detents = present == "half-sheet" ? [.medium(), .large()] : [.large()]
                sheet.selectedDetentIdentifier = present == "half-sheet" ? .medium : .large
                sheet.prefersGrabberVisible = present == "half-sheet"
            }
        }
        m.presentationController?.delegate = m
        m.isModalInPresentation = Render.host?.backState == 2
        modals.append(m)
        moving += 1
        view.window?.endEditing(true)
        from.present(m, animated: true) { [weak self] in
            self?.moving -= 1
            self?.later()
        }
    }

    /// The sheets and covers from `i` go in one dismissal; their screens end at its end (M4, in `settle`).
    private func dismissModals(from i: Int) {
        let by: UIViewController = i == 0 ? root : modals[i - 1]
        let going = modals[i]
        modals.removeSubrange(i...)
        // The user dragged it away already (`userClosed`): nothing to dismiss. A dismiss with nothing presented would take `by` itself.
        guard by.presentedViewController === going else {
            later()
            return
        }
        moving += 1
        view.window?.endEditing(true)
        // A cover takes the views under it out of the window: its own window tells whether the dismissal can animate.
        by.dismiss(animated: going.viewIfLoaded?.window != nil) { [weak self] in
            self?.moving -= 1
            self?.later()
        }
    }

    /// M2: the user dragged the sheet `m` down (or tapped above it) and UIKit dismissed it. The router closes it; when a guard held the
    /// close, the tree still has the sheet and `sync` presents it again.
    func userClosed(_ m: GroupController) {
        guard let i = modals.firstIndex(where: { $0 === m }) else { return }
        let first = m.firstKey
        modals.removeSubrange(i...)
        if let first { Render.host?.closeModal(first) }
        later()
    }

    /// The stack shows: its view, or the view of its top sheet or cover (a cover takes the views under it out of the window).
    var showing: Bool { viewIfLoaded?.window != nil || modals.last?.viewIfLoaded?.window != nil }

    /// One line for the probe of the live app: the screens of each group and the kind of each modal.
    var describe: String {
        let groups = [root] + modals
        let shown = groups.map { String($0.viewControllers.count) }.joined(separator: "+")
        let kinds = modals.map(\.kind).joined(separator: ",")
        let top = (groups.last?.topViewController as? ScreenController)?.navigationItem.title ?? ""
        let detent = modals.last?.sheetPresentationController?.selectedDetentIdentifier?.rawValue ?? "-"
        return "shown=\(shown) modals=\(kinds.isEmpty ? "-" : kinds) detent=\(detent) bar=\(groups.last?.isNavigationBarHidden == false) top=\(top)"
    }
}

/// One group of screens: UIKit's navigation controller, with its bar, its Back swipe and its Back menu. Each user Back goes to the
/// router (the Back button and the menu never pop by themselves); the container follows the tree.
@MainActor final class GroupController: UINavigationController, UINavigationControllerDelegate, UIGestureRecognizerDelegate,
    UIAdaptivePresentationControllerDelegate
{
    weak var owner: StackController?
    /// `push` for the stack itself, else how the group opened.
    let kind: String
    private var syncing = false

    init(kind: String) {
        self.kind = kind
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        delegate = self
        navigationBar.prefersLargeTitles = true
        interactivePopGestureRecognizer?.delegate = self
        if #available(iOS 26.0, *) { interactiveContentPopGestureRecognizer?.delegate = self }
    }

    var keys: [NodeKey] { viewControllers.compactMap { ($0 as? ScreenController)?.node.key } }
    var firstKey: NodeKey? { (viewControllers.first as? ScreenController)?.node.key }
    private var topKey: NodeKey? { (topViewController as? ScreenController)?.node.key }

    /// Shows `want`. True when a transition started: the rest of the sync waits for its end.
    func showScreens(_ want: [ScreenController]) -> Bool {
        let move = StackMove.of(keys, want.map(\.node.key))
        guard move != .none else { return false }
        // 6.4: a push takes the focus and closes the keyboard.
        if move == .push || move == .reset { viewIfLoaded?.window?.endEditing(true) }
        for (i, c) in want.enumerated() { c.place(index: i, kind: kind) }
        syncing = true
        setViewControllers(want, animated: move.animated && viewIfLoaded?.window != nil)
        syncing = false
        bar(animated: false)
        guard let t = transitionCoordinator else { return false }
        t.animate(alongsideTransition: nil) { [weak self] _ in self?.owner?.later() }
        return true
    }

    /// The bar of the top screen: shown or hidden (Container.barShown).
    func bar(animated: Bool) {
        guard let top = topViewController as? ScreenController else { return }
        let hide = !top.barShown
        if isNavigationBarHidden != hide { setNavigationBarHidden(hide, animated: animated) }
    }

    func navigationController(_: UINavigationController, willShow c: UIViewController, animated: Bool) {
        if let screen = c as? ScreenController { setNavigationBarHidden(!screen.barShown, animated: animated) }
        // O5, O3: the user's swipe goes to the router at its release, and only when it is not cancelled. A cancel calls this again for
        // the screen that stays, then the coordinator is not interactive: only the interactive call belongs to a pop.
        guard !syncing, let t = transitionCoordinator, t.isInteractive else { return }
        let from = (t.viewController(forKey: .from) as? ScreenController)?.node.key
        var told = false
        t.notifyWhenInteractionChanges { x in
            if !x.isCancelled, !told {
                told = true
                if let from { Render.host?.back(from) }
            }
        }
        t.animate(alongsideTransition: nil) { [weak self] x in
            if !x.isCancelled, !told {
                told = true
                if let from { Render.host?.back(from) }
            }
            self?.owner?.later()
        }
    }

    /// The Back swipe starts only when one entry back is free: a leave guard keeps the screen, and the Back button asks (6.3).
    func gestureRecognizerShouldBegin(_: UIGestureRecognizer) -> Bool {
        let free = viewControllers.count > 1 && transitionCoordinator == nil && Render.host?.backState == 1
        if free { view.window?.endEditing(true) }
        return free
    }

    /// The Back button: the router pops, then the container follows. A pop by the container comes here too, with one controller less.
    @objc(navigationBar:shouldPopItem:) func navigationBar(_ bar: UINavigationBar, shouldPop _: UINavigationItem) -> Bool {
        if syncing || viewControllers.count < (bar.items?.count ?? 0) { return true }
        userBack()
        return false
    }

    /// O5: the Back of the screen on top (the bar's Back, VoiceOver's escape, the probe).
    func userBack() {
        if let top = topKey { Render.host?.back(top) }
    }

    /// The long-press menu of the Back button: one navigation of several entries, which stops at a guarded screen (6.3).
    override func popToViewController(_ c: UIViewController, animated: Bool) -> [UIViewController]? {
        guard !syncing, let i = viewControllers.firstIndex(of: c), let top = topKey else { return super.popToViewController(c, animated: animated) }
        let n = Container.menuCount(index: i, count: viewControllers.count)
        if n > 0 { Render.host?.backMenu(top, count: n) }
        return nil
    }

    override func popToRootViewController(animated: Bool) -> [UIViewController]? {
        guard !syncing, let first = viewControllers.first else { return super.popToRootViewController(animated: animated) }
        return popToViewController(first, animated: animated)
    }

    /// The close (X) of the first screen of a sheet or a cover (M2).
    func userClose() {
        if let first = firstKey { Render.host?.closeModal(first) }
    }

    // MARK: the drag down of a sheet (M2)

    /// A guard holds the close: the sheet stays, and the router gives the page its question.
    func presentationControllerDidAttemptToDismiss(_: UIPresentationController) { userClose() }

    func presentationControllerShouldDismiss(_: UIPresentationController) -> Bool { Render.host?.backState == 1 }

    /// The drag ended with the sheet gone (a cancelled drag does not come here).
    func presentationControllerDidDismiss(_: UIPresentationController) { owner?.userClosed(self) }
}

/// One `screen`: SwiftUI draws its page; its bar is the navigation item (title, bar buttons, close), from the same tree.
@MainActor final class ScreenController: UIHostingController<ScreenBody> {
    let node: NodeModel
    var palette: PaletteColors {
        didSet { rootView = ScreenBody(node: node, palette: palette) }
    }
    private var index = 0
    private var kind = Screens.push
    private var buttonsShown = ""

    init(node: NodeModel, palette: PaletteColors) {
        self.node = node
        self.palette = palette
        super.init(rootView: ScreenBody(node: node, palette: palette))
        watch()
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }

    /// Its place in its group: the first screen of a sheet or a cover has a close in place of the Back.
    func place(index: Int, kind: String) {
        self.index = index
        self.kind = kind
        applyBar()
    }

    /// Container.barShown for this screen now.
    var barShown: Bool {
        let bar = ScreenPage.bar(of: node)
        let buttons = bar?.kids.filter { !$0.tag.isEmpty }.count ?? 0
        return Container.barShown(hidden: bar?.attrs["hidden"] != nil, title: node.title, buttons: buttons, index: index, present: kind)
    }

    private func watch() {
        withObservationTracking { applyBar() } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.watch() } }
        }
    }

    /// The title, the size of the bar and its buttons. A bar button is a press of its `button` (no `variant`: plain text).
    private func applyBar() {
        let bar = ScreenPage.bar(of: node)
        if navigationItem.title != node.title { navigationItem.title = node.title }
        navigationItem.largeTitleDisplayMode = bar?.attrs["size"] == "large" ? .always : .never
        let buttons = bar?.kids.filter { !$0.tag.isEmpty } ?? []
        let sign = buttons.map { "\($0.key.id).\($0.key.generation):\($0.label):\($0.enabled)" }.joined(separator: "|")
        if sign != buttonsShown {
            buttonsShown = sign
            // UIKit lays out the right items from the edge inwards.
            navigationItem.rightBarButtonItems = buttons.reversed().map { b in
                let key = b.key
                let item = UIBarButtonItem(title: b.label, primaryAction: UIAction { _ in MainActor.assumeIsolated { Render.host?.press(key) } })
                item.isEnabled = b.enabled
                if let name = b.attrs["aria-label"] { item.accessibilityLabel = name }
                return item
            }
        }
        if Container.closes(index: index, present: kind) {
            if navigationItem.leftBarButtonItem == nil {
                navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
                    MainActor.assumeIsolated { (self?.navigationController as? GroupController)?.userClose() }
                })
            }
        } else if navigationItem.leftBarButtonItem != nil {
            navigationItem.leftBarButtonItem = nil
        }
        (navigationController as? GroupController)?.bar(animated: false)
    }

    /// VoiceOver's escape takes the same way as the Back (3.3).
    override func accessibilityPerformEscape() -> Bool {
        guard let g = navigationController as? GroupController, g.topViewController === self else { return false }
        if Container.closes(index: index, present: kind) { g.userClose() } else { g.userBack() }
        return true
    }
}

/// The page of a screen in its controller, on the palette's surface. The palette of the tree above does not cross UIKit: it comes here.
struct ScreenBody: View {
    let node: NodeModel
    let palette: PaletteColors
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ScreenPage(node: node, drawsBar: false)
            .environment(\.boinkPalette, palette)
            .background(Style.token("surface", palette, dark: scheme == .dark).ignoresSafeArea())
    }
}
