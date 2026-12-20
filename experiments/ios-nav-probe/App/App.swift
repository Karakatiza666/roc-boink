import SwiftUI

@main struct NavProbeApp: App {
    @State private var owner = Owner()
    var body: some Scene { WindowGroup { RootView(owner: owner) } }
}

struct RootView: View {
    let owner: Owner
    private let uikit = Log.env["PROBE_ARM"] == "uikit"
    private let commands = ["push", "pop", "pop2", "repl", "hold", "hold1", "free", "pushNA", "popNA", "replNA", "push2", "state"]

    var body: some View {
        VStack(spacing: 0) {
            if uikit {
                UIKitStack(owner: owner, entries: owner.entries, held: owner.held).ignoresSafeArea(.container, edges: .top)
            } else {
                SwiftUIStack(owner: owner)
            }
            // The buttons are outside of the stack, so a transition does not move them.
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 6), spacing: 4) {
                ForEach(commands, id: \.self) { c in
                    Button(c) { owner.run(c) }.accessibilityIdentifier("c-" + c)
                        .font(.system(size: 11)).frame(maxWidth: .infinity, minHeight: 32).background(Color.gray.opacity(0.2))
                }
            }.padding(4)
        }
        .onAppear { Watch.shared.kick() }
    }
}

/// The first form of section 3.3: the documented API only.
struct SwiftUIStack: View {
    let owner: Owner
    @Namespace private var ns

    var body: some View {
        let path = owner.entries
        let _ = owner.tick
        NavigationStack(path: Binding(get: { owner.entries }, set: { owner.set($0) })) {
            SwiftUIScreen(owner: owner, entry: .root, depth: path.count, ns: ns)
                .navigationDestination(for: Entry.self) { e in
                    SwiftUIScreen(owner: owner, entry: e, depth: path.count, ns: ns)
                }
        }
    }
}

struct SwiftUIScreen: View {
    let owner: Owner
    let entry: Entry
    let depth: Int
    let ns: Namespace.ID

    var body: some View {
        let held = owner.isHeld(entry)
        ScreenView(owner: owner, entry: entry, ns: ns)
            .id(owner.mutant("fresh") ? depth : 0)
            .navigationTitle(entry.title)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(held)
            .toolbar {
                if held {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("OwnBack") { owner.ownBack(entry) }.accessibilityIdentifier("own-back")
                    }
                }
            }
            .modifier(ZoomTo(on: owner.zoom && entry.id != 0, from: entry.parent, ns: ns))
    }
}

struct ZoomTo: ViewModifier {
    let on: Bool
    let from: Int
    let ns: Namespace.ID
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), on {
            content.navigationTransition(.zoom(sourceID: from, in: ns))
        } else { content }
    }
}

struct ZoomFrom: ViewModifier {
    let on: Bool
    let id: Int
    let ns: Namespace.ID?
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), on, let ns {
            content.matchedTransitionSource(id: id, in: ns)
        } else { content }
    }
}

/// Lives as long as the state of the screen does.
final class Life: ObservableObject {
    let id: Int
    init(_ id: Int) { self.id = id; Log.add("state made id=\(id)") }
    deinit { Log.add("state freed id=\(id)") }
}

/// The content of one screen, the same for both containers.
struct ScreenView: View {
    let owner: Owner
    let entry: Entry
    let ns: Namespace.ID?
    @StateObject private var life: Life
    @State private var count = 0
    @State private var text = ""
    @FocusState private var focus: Bool

    init(owner: Owner, entry: Entry, ns: Namespace.ID?) {
        self.owner = owner; self.entry = entry; self.ns = ns
        _life = StateObject(wrappedValue: Life(entry.id))
    }

    var body: some View {
        let id = entry.id
        List {
            Text("Body \(id)").accessibilityIdentifier("body-\(id)").modifier(ZoomFrom(on: owner.zoom, id: id, ns: ns))
            Button("Count \(count)") { count += 1 }.accessibilityIdentifier("count-\(id)")
            TextField("Text", text: $text).accessibilityIdentifier("field-\(id)").focused($focus).autocorrectionDisabled()
            ForEach(0 ..< 60, id: \.self) { n in
                Text("Row \(n) of \(id)").accessibilityIdentifier("row-\(id)-\(n)")
            }
        }
        .onAppear { Log.add("onAppear id=\(id)") }
        .onDisappear {
            Log.add("onDisappear id=\(id)")
            if owner.mutant("twice") { Log.add("onDisappear id=\(id)") }
        }
        .onChange(of: focus) { _, now in Log.add("focus id=\(id) \(now)") }
    }
}
