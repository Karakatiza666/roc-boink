// The controls that set a value without typing: `switch`, `radio`, `stepper` and the `step` of a
// `slider`.

import AppKit

/// A `<switch title="...">`: an NSSwitch with its title beside it. The switch, not the row, is the
/// element (`Node.control`). The row is not an NSStackView, which the host arranges by the node's
/// children.
final class SwitchRow: NSView {
    let toggle = NSSwitch()
    let caption = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        toggle.translatesAutoresizingMaskIntoConstraints = false
        caption.translatesAutoresizingMaskIntoConstraints = false
        addSubview(toggle)
        addSubview(caption)
        let pins = [
            toggle.leadingAnchor.constraint(equalTo: leadingAnchor),
            toggle.topAnchor.constraint(equalTo: topAnchor),
            toggle.bottomAnchor.constraint(equalTo: bottomAnchor),
            caption.leadingAnchor.constraint(equalTo: toggle.trailingAnchor, constant: 8),
            caption.trailingAnchor.constraint(equalTo: trailingAnchor),
            caption.centerYAnchor.constraint(equalTo: toggle.centerYAnchor),
        ]
        appkitCount("constraints", pins.count)
        NSLayoutConstraint.activate(pins)
        setContentHuggingPriority(.defaultHigh, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatal("SwitchRow is not archived") }
}

extension Host {
    /// The most tick marks a stepped slider draws. A longer scale still snaps, with no marks.
    private static let maxSliderTicks = 100

    func makeSwitch(_ n: Node) -> NSView {
        let row = SwitchRow()
        row.toggle.target = self
        row.toggle.action = #selector(switched(_:))
        byView[ObjectIdentifier(row.toggle)] = n
        return row
    }

    func makeStepper() -> NSStepper {
        let stepper = NSStepper()
        stepper.minValue = 0
        stepper.maxValue = 100
        stepper.increment = 1
        stepper.valueWraps = false
        stepper.target = self
        stepper.action = #selector(stepped(_:))
        return stepper
    }

    /// The attributes of these controls that `applyAttr` does not handle. False: not one of them.
    func applyChoiceAttr(_ n: Node, _ name: String, _ value: String?) -> Bool {
        switch (n.view, name) {
        // The switch is named by its `aria-label`, else by its title.
        case (let row as SwitchRow, "title"), (let row as SwitchRow, "aria-label"):
            row.caption.stringValue = n.attrs["title"] ?? ""
            let label = Host.accessibleName(n.attrs["aria-label"]) ?? Host.accessibleName(n.attrs["title"])
            row.toggle.setAccessibilityLabel(label)
            row.toggle.cell?.setAccessibilityLabel(label)
        case (let row as SwitchRow, "checked"):
            row.toggle.state = value == "true" ? .on : .off
        case (let stepper as NSStepper, "min"):
            stepper.minValue = Double(value ?? "") ?? 0
            applyAttr(n, "value", n.attrs["value"])
        case (let stepper as NSStepper, "max"):
            stepper.maxValue = Double(value ?? "") ?? 100
            applyAttr(n, "value", n.attrs["value"])
        case (let stepper as NSStepper, "step"):
            stepper.increment = Double(value ?? "") ?? 1
        case (let stepper as NSStepper, "wraps"):
            stepper.valueWraps = value != nil
        case (let stepper as NSStepper, "value"):
            let v = Double(value ?? "") ?? 0
            if stepper.doubleValue != v { stepper.doubleValue = v }
        case (let slider as NSSlider, "step"):
            setTicks(slider, n)
            applyAttr(n, "value", n.attrs["value"])
        default:
            return false
        }
        return true
    }

    /// The tick marks of a slider with a `step`: one for each value, when the range is a whole
    /// number of steps and there are at most `maxSliderTicks`.
    func setTicks(_ slider: NSSlider, _ n: Node) {
        let step = n.attrs["step"].flatMap { Double($0) } ?? 0
        let span = slider.maxValue - slider.minValue
        var marks = 0
        if step > 0, span >= 0, span.truncatingRemainder(dividingBy: step) == 0 {
            let count = Int(span / step) + 1
            if count <= Host.maxSliderTicks { marks = count }
        }
        slider.numberOfTickMarks = marks
        slider.allowsTickMarkValuesOnly = marks > 0
    }

    /// `value` on the slider's scale: inside its range, and on a `step` from `min`.
    func onScale(_ value: Double, _ slider: NSSlider, _ n: Node) -> Double {
        var v = value
        if let step = n.attrs["step"].flatMap({ Double($0) }), step > 0 {
            v = slider.minValue + ((v - slider.minValue) / step).rounded() * step
        }
        return min(max(v, slider.minValue), slider.maxValue)
    }

    @objc func radioPicked(_ sender: NSButton) {
        guard let n = byView[ObjectIdentifier(sender)] else { return }
        // AppKit has checked this radio and unchecked those beside it. Each with a `checked`
        // shows the engine's state until it answers.
        for case let radio as NSButton in sender.superview?.subviews ?? [] {
            guard let other = byView[ObjectIdentifier(radio)], other.name == Host.elementName("radio"), let checked = other.attrs["checked"] else { continue }
            radio.state = checked == "true" ? .on : .off
        }
        dispatch("change", at: n, flag: true)
    }

    @objc func switched(_ sender: NSSwitch) {
        guard let n = byView[ObjectIdentifier(sender)] else { return }
        let on = sender.state == .on
        // Keep showing the engine's state until it answers.
        sender.state = n.attrs["checked"] == "true" ? .on : .off
        dispatch("change", at: n, flag: on)
    }

    @objc func stepped(_ sender: NSStepper) {
        guard let n = byView[ObjectIdentifier(sender)] else { return }
        let picked = sender.doubleValue
        // With a `value`, keep showing the engine's until it answers.
        if let held = n.attrs["value"].flatMap({ Double($0) }) { sender.doubleValue = held }
        dispatch("input", at: n, text: String(Int(picked.rounded())))
    }
}
