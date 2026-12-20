import SwiftUI
import UIKit

/// The second form of section 3.3: a UINavigationController that the owner drives.
struct UIKitStack: UIViewControllerRepresentable {
    let owner: Owner
    let entries: [Entry]
    let held: Set<Int>

    func makeUIViewController(context: Context) -> StackController { StackController(owner: owner) }
    func updateUIViewController(_ c: StackController, context: Context) {
        c.sync(animated: !context.transaction.disablesAnimations)
    }
}

final class ScreenController: UIHostingController<ScreenView> {
    let entry: Entry
    init(owner: Owner, entry: Entry) {
        self.entry = entry
        super.init(rootView: ScreenView(owner: owner, entry: entry, ns: nil))
        navigationItem.title = entry.title
        navigationItem.largeTitleDisplayMode = .never
        if #available(iOS 18.0, *), owner.zoom, entry.id != 0 {
            let o = UIViewController.Transition.ZoomOptions()
            o.interactiveDismissShouldBegin = { x in
                let free = !owner.isHeld(entry)
                Log.add("gate zoom willBegin=\(x.willBegin) free=\(free)")
                return x.willBegin && free
            }
            preferredTransition = .zoom(options: o) { _ in nil }
        }
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }
}

final class StackController: UINavigationController, UINavigationControllerDelegate, UIGestureRecognizerDelegate {
    private let owner: Owner
    private var live: [Int: ScreenController] = [:]
    private var syncing = false

    init(owner: Owner) {
        self.owner = owner
        super.init(nibName: nil, bundle: nil)
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        delegate = self
        interactivePopGestureRecognizer?.delegate = self
        if #available(iOS 26.0, *) { interactiveContentPopGestureRecognizer?.delegate = self }
        sync(animated: false)
    }

    private var shown: [Entry] { viewControllers.compactMap { ($0 as? ScreenController)?.entry } }

    /// Makes the container equal to the owner. During a transition it waits for the end.
    func sync(animated: Bool) {
        guard isViewLoaded else { return }
        let want = [Entry.root] + owner.entries
        guard want != shown else { return }
        if transitionCoordinator != nil { Log.add("sync waits"); return }
        if owner.mutant("fresh") { live = [:] }
        for e in want where live[e.id] == nil { live[e.id] = ScreenController(owner: owner, entry: e) }
        syncing = true
        setViewControllers(want.map { live[$0.id]! }, animated: animated && viewIfLoaded?.window != nil)
        syncing = false
        if let c = transitionCoordinator {
            c.animate(alongsideTransition: nil) { _ in self.settleSoon() }
        } else { settleSoon() }
    }

    private func settleSoon() {
        DispatchQueue.main.async {
            guard self.transitionCoordinator == nil else { return }
            self.sync(animated: true)
            guard self.transitionCoordinator == nil else { return }
            let keep = Set(([Entry.root] + self.owner.entries).map(\.id))
            for id in self.live.keys.sorted() where !keep.contains(id) {
                self.live[id] = nil
                Log.add("left id=\(id)")
                if self.owner.mutant("twice") { Log.add("left id=\(id)") }
            }
        }
    }

    /// The user's gesture: the owner hears of it at the release, and only when it is not cancelled.
    /// A cancel calls this again for the screen that stays, and then the coordinator is not interactive:
    /// only the first call, the interactive one, belongs to a pop. A pop by the Back button does not come here first.
    func navigationController(_: UINavigationController, willShow c0: UIViewController, animated _: Bool) {
        guard !syncing, let c = transitionCoordinator else { return }
        guard c.isInteractive else { Log.add("willShow \(Watch.title(c0)), not a gesture"); return }
        let from = (c.viewController(forKey: .from) as? ScreenController)?.entry
        var told = false
        c.notifyWhenInteractionChanges { x in
            Log.add("report cancelled=\(x.isCancelled)")
            if !x.isCancelled, !told { told = true; self.finished(from) }
        }
        c.animate(alongsideTransition: nil) { x in
            if !x.isCancelled, !told { self.finished(from) }
            self.settleSoon()
        }
    }

    private func finished(_ from: Entry?) {
        guard let from, owner.entries.last == from else { Log.add("gesture of \(from?.id ?? -1) ignored"); return }
        Log.add("gesture pops id=\(from.id)")
        owner.userPop(to: Array(owner.entries.dropLast()))
        owner.trigger("set")
    }

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        let top = (topViewController as? ScreenController)?.entry
        let ok = viewControllers.count > 1 && transitionCoordinator == nil && top.map { !owner.isHeld($0) } == true
        Log.add("gate \(g.name ?? "?") begin=\(ok)")
        return ok
    }

    /// The Back button. The owner pops, then the container follows. A pop by code comes here too, with one controller less.
    @objc(navigationBar:shouldPopItem:) func navigationBar(_ bar: UINavigationBar, shouldPop _: UINavigationItem) -> Bool {
        let byCode = syncing || viewControllers.count < (bar.items?.count ?? 0)
        Log.add("bar shouldPop byCode=\(byCode)")
        if byCode { return true }
        owner.userPop(to: Array(owner.entries.dropLast()))
        return false
    }

    /// The long-press menu of the Back button.
    override func popToViewController(_ c: UIViewController, animated: Bool) -> [UIViewController]? {
        guard !syncing, let i = viewControllers.firstIndex(of: c) else { return super.popToViewController(c, animated: animated) }
        Log.add("menu pop to index=\(i)")
        owner.userPop(to: Array(owner.entries.prefix(i)))
        return nil
    }
}
