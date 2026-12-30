// The elements that show a value or hold other views: `ui-link`, `ui-meter` and the spinner of
// `ui-progress`.

import AppKit

/// A `<link>`: a borderless button that reads as a link.
final class LinkButton: NSButton {
    override var isEnabled: Bool {
        didSet { show(attributedTitle.string) }
    }

    func show(_ text: String) {
        attributedTitle = NSAttributedString(string: text, attributes: [
            .foregroundColor: isEnabled ? NSColor.linkColor : NSColor.disabledControlTextColor,
            .font: font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize),
        ])
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: isEnabled ? .pointingHand : .arrow)
    }
}

extension Host {
    func makeLink() -> NSView {
        let link = LinkButton(frame: .zero)
        link.isBordered = false
        link.setButtonType(.momentaryChange)
        link.target = self
        link.action = #selector(followed(_:))
        // A single-celled control's AX element is its cell.
        link.setAccessibilityRole(.link)
        link.cell?.setAccessibilityRole(.link)
        return link
    }

    @objc func followed(_ sender: NSButton) {
        guard let n = byView[ObjectIdentifier(sender)] else { return }
        buttonClick(n)
        follow(n)
    }

    /// Where a link goes, after its `click` handlers: an `href` from `/` is a push of the route,
    /// any other opens with the system (not in a driven run).
    func follow(_ n: Node) {
        guard let href = n.attrs["href"], !href.isEmpty else { return }
        if Host.isRoute(href) {
            pushRoute(href)
        } else if !driven, let url = URL(string: href) {
            NSWorkspace.shared.open(url)
        }
    }

    /// `/path`, but not `//host`.
    static func isRoute(_ href: String) -> Bool {
        href.hasPrefix("/") && !href.hasPrefix("//")
    }

    func makeMeter() -> NSView {
        let meter = NSLevelIndicator()
        meter.levelIndicatorStyle = .continuousCapacity
        meter.isEditable = false
        meter.minValue = 0
        meter.maxValue = 1
        meter.isContinuous = false
        meter.target = self
        meter.action = #selector(leveled(_:))
        return meter
    }

    @objc func leveled(_ sender: NSLevelIndicator) {
        guard let n = byView[ObjectIdentifier(sender)] else { return }
        let picked = sender.doubleValue
        // With a `value`, keep showing the engine's until it answers.
        if let held = n.attrs["value"].flatMap({ Double($0) }) { sender.doubleValue = held }
        dispatch("change", at: n, text: picked == picked.rounded() ? String(Int(picked)) : String(picked))
    }

    /// `ui-progress spinner`: a ring, indeterminate (and turning) without a `value`.
    func makeProgress(_ n: Node) -> NSView {
        let bar = NSProgressIndicator()
        bar.isIndeterminate = false
        bar.minValue = 0
        if n.attrs["spinner"] == nil {
            bar.style = .bar
            return bar
        }
        bar.style = .spinning
        if n.attrs["value"] == nil {
            bar.isIndeterminate = true
            bar.startAnimation(nil)
        }
        return bar
    }

    /// The attributes of these elements that `applyAttr` does not handle. False: not one of them.
    func applyGroupAttr(_ n: Node, _ name: String, _ value: String?) -> Bool {
        switch (n.view, name) {
        // The link is titled by its text (`refresh`); `href` is read when it is followed.
        case (is LinkButton, "href"):
            break
        case (let meter as NSLevelIndicator, "min"):
            meter.minValue = Double(value ?? "") ?? 0
            setMeter(meter, n)
        case (let meter as NSLevelIndicator, "max"):
            meter.maxValue = Double(value ?? "") ?? 1
            setMeter(meter, n)
        case (let meter as NSLevelIndicator, "value"), (let meter as NSLevelIndicator, "low"),
             (let meter as NSLevelIndicator, "high"), (let meter as NSLevelIndicator, "optimum"):
            setMeter(meter, n)
        case (let meter as NSLevelIndicator, "kind"):
            switch value ?? "continuous" {
            case "continuous": meter.levelIndicatorStyle = .continuousCapacity
            case "discrete": meter.levelIndicatorStyle = .discreteCapacity
            case "rating": meter.levelIndicatorStyle = .rating
            case "relevancy": meter.levelIndicatorStyle = .relevancy
            case let other: fatal("meter kind \(other) is not continuous, discrete, rating or relevancy")
            }
        case (let meter as NSLevelIndicator, "editable"):
            meter.isEditable = value != nil
        case (let bar as NSProgressIndicator, "value") where bar.style == .spinning:
            if let value {
                bar.stopAnimation(nil)
                bar.isIndeterminate = false
                bar.doubleValue = Double(value) ?? 0
            } else {
                bar.isIndeterminate = true
                bar.startAnimation(nil)
            }
        default:
            return false
        }
        return true
    }

    /// The level and its colours, after any of the numbers changed: attributes arrive in any
    /// order. As html: with `optimum` under `low`, high levels are bad; over `high`, low levels.
    private func setMeter(_ meter: NSLevelIndicator, _ n: Node) {
        func number(_ name: String) -> Double? { n.attrs[name].flatMap { Double($0) } }
        let low = number("low") ?? meter.minValue
        let high = number("high") ?? meter.maxValue
        // A level the value never reaches: no warning and no critical colour.
        var warning = meter.maxValue + 1
        var critical = meter.maxValue + 1
        if let optimum = number("optimum") {
            if optimum < low {
                warning = low
                critical = high
            } else if optimum > high {
                warning = high
                critical = low
            }
        }
        meter.warningValue = warning
        meter.criticalValue = critical
        meter.doubleValue = number("value") ?? meter.minValue
    }
}
