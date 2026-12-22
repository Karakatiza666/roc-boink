// The plain drawing of the native stack: no UIKit container, no transitions and no gestures.
// NV12 replaces the bodies of StackView, ScreenPage and TabsView with Navigation.swift and keeps their names (the hook).
import SwiftUI

/// `stack`: it shows only its top screen that does not leave.
@MainActor struct StackView: View {
    let node: NodeModel

    var body: some View {
        let screens = node.kids.filter { $0.tag == Screens.screenTag && !$0.leaving }
        ZStack(alignment: .topLeading) {
            if let top = screens.last {
                let first = top === screens.first
                // A sheet or a cover shows as a plain page. Its bar has a Close in place of the Back.
                let modal = !first && Screens.modals.contains(top.attrs[Screens.presentAttr] ?? "")
                ScreenPage(node: top, first: first, modal: modal).id(top.key)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// `screen`: the bar, then the page.
@MainActor struct ScreenPage: View {
    let node: NodeModel
    let first: Bool
    let modal: Bool

    init(node: NodeModel, first: Bool = true, modal: Bool = false) {
        self.node = node
        self.first = first
        self.modal = modal
    }

    var body: some View {
        let bar = Self.bar(of: node)
        let buttons = bar?.kids.filter { !$0.tag.isEmpty } ?? []
        // The attribute `hidden` is a flag: its presence hides the bar.
        let shown = bar?.attrs["hidden"] == nil && (!node.title.isEmpty || !first || !buttons.isEmpty)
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
    private static func bar(of node: NodeModel) -> NodeModel? {
        for kid in node.kids {
            if kid.tag == "bar", !kid.leaving { return kid }
            if kid.tag != Screens.stackTag, kid.tag != "list", let found = bar(of: kid) { return found }
        }
        return nil
    }
}

/// `tabs`: the stack of the selected tab over a tab bar with one button for each `tab`.
@MainActor struct TabsView: View {
    let node: NodeModel

    var body: some View {
        let tabs = node.kids.filter { $0.tag == Screens.tabTag }
        let selected = tabs.first { $0.attrs[Screens.selectedAttr] != nil }
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                if let stack = selected?.kids.first(where: { $0.tag == Screens.stackTag && !$0.leaving }) {
                    StackView(node: stack).id(stack.key)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            HStack(spacing: 0) {
                ForEach(Array(tabs.enumerated()), id: \.element.key) { index, tab in
                    item(tab, index: index, on: tab === selected)
                }
            }
        }
    }

    private func item(_ tab: NodeModel, index: Int, on: Bool) -> some View {
        Button {
            Render.host?.selectTab(index)
        } label: {
            VStack(spacing: 2) {
                if let image = tab.kids.first(where: { $0.tag == "image" }) {
                    ImageView(node: image, tint: true).frame(width: 24, height: 24)
                }
                Text(verbatim: tab.attrs["title"] ?? "").font(.caption).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 49)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(on ? Color.accentColor : Color.secondary)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
