// The views of the native stack: `stack` (the UIKit container of Navigation.swift), `screen` (its page; with no container also its bar)
// and `tabs` (SwiftUI's TabView, each tab with its own stack).
import SwiftUI

/// `stack`: UIKit's navigation controller and the sheets and covers that it presents (Navigation.swift). The key of the node is the
/// identity of the container: a new stack is a new container.
@MainActor struct StackView: View {
    let node: NodeModel
    @Environment(\.boinkPalette) private var palette

    var body: some View {
        StackContainer(node: node, palette: palette)
            .id(node.key)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// `screen`: the bar, then the page. In a container (`drawsBar` false) UIKit draws the bar from the navigation item.
@MainActor struct ScreenPage: View {
    let node: NodeModel
    let first: Bool
    let modal: Bool
    let drawsBar: Bool

    init(node: NodeModel, first: Bool = true, modal: Bool = false, drawsBar: Bool = true) {
        self.node = node
        self.first = first
        self.modal = modal
        self.drawsBar = drawsBar
    }

    var body: some View {
        let bar = Self.bar(of: node)
        let buttons = bar?.kids.filter { !$0.tag.isEmpty } ?? []
        // The attribute `hidden` is a flag: its presence hides the bar.
        let shown = drawsBar && bar?.attrs["hidden"] == nil && (!node.title.isEmpty || !first || !buttons.isEmpty)
        VStack(spacing: 0) {
            if shown {
                header(large: bar?.attrs["size"] == "large", buttons: buttons)
                Divider()
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(node.kids.filter { $0 !== bar }) { NodeView(node: $0) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func header(large: Bool, buttons: [NodeModel]) -> some View {
        HStack(spacing: 8) {
            if !first {
                Button {
                    if modal { Render.host?.closeModal(node.key) } else { Render.host?.back(node.key) }
                } label: {
                    Image(systemName: modal ? "xmark" : "chevron.left").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(Text(verbatim: modal ? "Close" : "Back"))
            }
            Text(verbatim: node.title)
                .font(large ? Font.largeTitle : Font.headline)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(buttons) { NodeView(node: $0) }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
    }

    /// The first `bar` of the screen that does not leave, not in a nested `stack` or `list`.
    static func bar(of node: NodeModel) -> NodeModel? {
        for kid in node.kids {
            if kid.tag == "bar", !kid.leaving { return kid }
            if kid.tag != Screens.stackTag, kid.tag != "list", let found = bar(of: kid) { return found }
        }
        return nil
    }
}

/// `tabs` (NV11): SwiftUI's TabView, one tab for each `tab` (its title and the icon of its `image` child), each with its own stack and
/// its own state. A tap selects the tab through the router (T3): the tree tells which tab shows. A tab that was never selected has no
/// stack yet.
@MainActor struct TabsView: View {
    let node: NodeModel

    var body: some View {
        let tabs = node.kids.filter { $0.tag == Screens.tabTag }
        let selected = max(0, tabs.firstIndex { $0.attrs[Screens.selectedAttr] != nil } ?? 0)
        TabView(selection: Binding(get: { selected }, set: { k in MainActor.assumeIsolated { if k != selected { Render.host?.selectTab(k) } } })) {
            ForEach(Array(tabs.enumerated()), id: \.element.key) { index, tab in
                page(tab)
                    .tabItem { item(tab) }
                    .tag(index)
            }
        }
    }

    @ViewBuilder private func page(_ tab: NodeModel) -> some View {
        if let stack = tab.kids.first(where: { $0.tag == Screens.stackTag && !$0.leaving }) {
            StackView(node: stack)
        } else {
            Color.clear
        }
    }

    /// A tab item takes only a text and an image: the image of the app, else the system symbol (ImageView.resolve).
    @ViewBuilder private func item(_ tab: NodeModel) -> some View {
        let title = Text(verbatim: tab.attrs["title"] ?? "")
        if let image = tab.kids.first(where: { $0.tag == "image" }).flatMap(ImageView.resolve) {
            Label { title } icon: { image.renderingMode(.template) }
        } else {
            title
        }
    }
}
