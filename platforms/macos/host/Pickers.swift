// `ui-date-picker`, `ui-time-picker` and `ui-color-picker`. Each value is the text of the web's
// `input` of the same kind: `YYYY-MM-DD`, `HH:MM` or `HH:MM:SS`, `#rrggbb` (`#rrggbbaa` with
// `alpha`). A date is a calendar date, not an instant, so the pickers work in UTC.

import AppKit

/// A `<date-picker>` or a `<time-picker>`.
final class CivilPicker: NSDatePicker {
    var showsDate = true
    /// True after the host logged a value that does not read.
    var warned = false
}

/// A `<color-picker>`.
final class ColorPicker: NSColorWell {
    var hasAlpha = false
    var warned = false
}

/// The value texts of the pickers.
enum PickerText {
    static let secondsPerDay = 86400

    /// Days since 1970-01-01 of a proleptic Gregorian date (H. Hinnant, "chrono-compatible
    /// low-level date algorithms").
    static func days(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yearOfEra = y - era * 400
        let monthFromMarch = (month + 9) % 12
        let dayOfYear = (153 * monthFromMarch + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146097 + dayOfEra - 719468
    }

    static func date(of days: Int) -> (year: Int, month: Int, day: Int) {
        let z = days + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let dayOfEra = z - era * 146097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36524 - dayOfEra / 146096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let monthFromMarch = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * monthFromMarch + 2) / 5 + 1
        let month = monthFromMarch < 10 ? monthFromMarch + 3 : monthFromMarch - 9
        return (yearOfEra + era * 400 + (month <= 2 ? 1 : 0), month, day)
    }

    private static func number(_ text: Substring, digits: Int) -> Int? {
        guard text.count == digits, text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(text)
    }

    /// `YYYY-MM-DD` as seconds since 1970 at midnight UTC.
    static func dateSeconds(_ text: String) -> Int? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, let y = number(parts[0], digits: 4), let m = number(parts[1], digits: 2),
              let d = number(parts[2], digits: 2) else { return nil }
        let days = PickerText.days(year: y, month: m, day: d)
        guard date(of: days) == (y, m, d) else { return nil }
        return days * secondsPerDay
    }

    /// `HH:MM` or `HH:MM:SS` as seconds after midnight.
    static func timeSeconds(_ text: String) -> Int? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3, let h = number(parts[0], digits: 2), h < 24,
              let m = number(parts[1], digits: 2), m < 60 else { return nil }
        var s = 0
        if parts.count == 3 {
            guard let v = number(parts[2], digits: 2), v < 60 else { return nil }
            s = v
        }
        return h * 3600 + m * 60 + s
    }

    static func seconds(_ text: String, date: Bool) -> Int? {
        date ? dateSeconds(text) : timeSeconds(text)
    }

    private static func two(_ n: Int) -> String {
        n < 10 ? "0\(n)" : String(n)
    }

    /// The value text of an instant of a picker: its date, or its time of day.
    static func text(seconds: Int, date isDate: Bool, withSeconds: Bool) -> String {
        let day = (seconds >= 0 ? seconds : seconds - secondsPerDay + 1) / secondsPerDay
        if isDate {
            let (y, m, d) = date(of: day)
            let pad = String(repeating: "0", count: max(0, 4 - String(y).count))
            return "\(pad)\(y)-\(two(m))-\(two(d))"
        }
        let t = seconds - day * secondsPerDay
        let clock = "\(two(t / 3600)):\(two(t / 60 % 60))"
        return withSeconds ? "\(clock):\(two(t % 60))" : clock
    }

    /// `#rrggbb` or `#rrggbbaa` as four parts from 0 to 1.
    static func color(_ text: String) -> (r: Double, g: Double, b: Double, a: Double)? {
        guard text.first == "#", text.count == 7 || text.count == 9, let n = UInt32(text.dropFirst(), radix: 16) else { return nil }
        let word = text.count == 7 ? (n << 8 | 0xff) : n
        func part(_ shift: UInt32) -> Double { Double((word >> shift) & 0xff) / 255 }
        return (part(24), part(16), part(8), part(0))
    }

    static func hex(_ part: Double) -> String {
        let n = Int((min(1, max(0, part)) * 255).rounded())
        return (n < 16 ? "0" : "") + String(n, radix: 16)
    }
}

extension Host {
    func makePicker(showsDate: Bool) -> NSView {
        let picker = CivilPicker(frame: .zero)
        picker.showsDate = showsDate
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = showsDate ? .yearMonthDay : .hourMinute
        var calendar = Calendar(identifier: .gregorian)
        let utc = TimeZone(secondsFromGMT: 0) ?? .current
        calendar.timeZone = utc
        picker.calendar = calendar
        picker.timeZone = utc
        picker.target = self
        picker.action = #selector(civilPicked(_:))
        return picker
    }

    func makeColorPicker() -> NSView {
        let well = ColorPicker(frame: .zero)
        if #available(macOS 13.0, *) { well.colorWellStyle = .minimal }
        well.target = self
        well.action = #selector(colorPicked(_:))
        return well
    }

    private func pickerText(_ picker: CivilPicker) -> String {
        PickerText.text(seconds: Int(picker.dateValue.timeIntervalSince1970.rounded(.down)), date: picker.showsDate, withSeconds: picker.datePickerElements == .hourMinuteSecond)
    }

    private func colorText(_ well: ColorPicker) -> String {
        guard let color = well.color.usingColorSpace(.sRGB) else { return "#000000" }
        let rgb = "#" + PickerText.hex(Double(color.redComponent)) + PickerText.hex(Double(color.greenComponent)) + PickerText.hex(Double(color.blueComponent))
        return well.hasAlpha ? rgb + PickerText.hex(Double(color.alphaComponent)) : rgb
    }

    @objc func civilPicked(_ sender: CivilPicker) {
        guard let n = byView[ObjectIdentifier(sender)] else { return }
        dispatch("change", at: n, text: pickerText(sender))
    }

    @objc func colorPicked(_ sender: ColorPicker) {
        guard let n = byView[ObjectIdentifier(sender)] else { return }
        dispatch("change", at: n, text: colorText(sender))
    }

    /// The attributes of the pickers that `applyAttr` does not handle. False: not one of them.
    func applyPickerAttr(_ n: Node, _ name: String, _ value: String?) -> Bool {
        switch (n.view, name) {
        case (let picker as CivilPicker, "value"):
            showValue(picker, value)
        case (let picker as CivilPicker, "min"):
            picker.minDate = bound(picker, value)
            showValue(picker, n.attrs["value"])
        case (let picker as CivilPicker, "max"):
            picker.maxDate = bound(picker, value)
            showValue(picker, n.attrs["value"])
        case (let picker as CivilPicker, "seconds"):
            picker.datePickerElements = value == nil ? .hourMinute : .hourMinuteSecond
            showValue(picker, n.attrs["value"])
        case (let picker as CivilPicker, "look"):
            picker.datePickerStyle = value == "calendar" ? .clockAndCalendar : .textFieldAndStepper
        case (let well as ColorPicker, "value"):
            showValue(well, value)
        case (let well as ColorPicker, "alpha"):
            well.hasAlpha = value != nil
            if value != nil { NSColorPanel.shared.showsAlpha = true }
            showValue(well, n.attrs["value"])
        default:
            return false
        }
        return true
    }

    private func bound(_ picker: CivilPicker, _ text: String?) -> Date? {
        guard let text, let seconds = PickerText.seconds(text, date: picker.showsDate) else { return nil }
        return Date(timeIntervalSince1970: Double(seconds))
    }

    /// Show `value`, unless the picker shows it already (the user's typing is not redone). A
    /// value that does not read changes nothing.
    private func showValue(_ picker: CivilPicker, _ value: String?) {
        guard let value, !value.isEmpty else { return }
        guard let seconds = PickerText.seconds(value, date: picker.showsDate) else {
            warnOnce(&picker.warned, value)
            return
        }
        if pickerText(picker) != value { picker.dateValue = Date(timeIntervalSince1970: Double(seconds)) }
    }

    private func showValue(_ well: ColorPicker, _ value: String?) {
        guard let value, !value.isEmpty else { return }
        guard let c = PickerText.color(value) else {
            warnOnce(&well.warned, value)
            return
        }
        if colorText(well) != value.lowercased() {
            well.color = NSColor(srgbRed: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: CGFloat(c.a))
        }
    }

    private func warnOnce(_ warned: inout Bool, _ value: String) {
        if warned { return }
        warned = true
        fputs("boink-macos: a picker does not read the value \"\(value)\"\n", __stderrp)
    }
}
