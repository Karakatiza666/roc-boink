// The formats of the user's region (core `Region`): the answer of `Io` kind 200
// (`boink_host_region`) and the events of `<boink:region>`. The wire is one `key\tvalue` line for
// each fact (packages/core/Region.roc). A test build reads the engine's fixtures
// (engine/svc_region.zig), so a spec gives the same text on every machine.

import AppKit
import BoinkEngine
#if BOINK_TEST
import BoinkEngineTest
#endif

enum RegionFormats {
    /// The SUB kind of `<boink:region>` (packages/macos/boink.zon).
    static let subKind = "boink:core.Region"

    static func current() -> String {
        #if BOINK_TEST
        var len = 0
        let bytes = boink_engine_test_region_wire(&len)
        return String(decoding: UnsafeBufferPointer(start: bytes, count: len), as: UTF8.self)
        #else
        return wire(Locale.current, TimeZone.current)
        #endif
    }

    static func wire(_ locale: Locale, _ zone: TimeZone) -> String {
        let number = NumberFormatter()
        number.locale = locale
        number.numberStyle = .decimal
        let percent = NumberFormatter()
        percent.locale = locale
        percent.numberStyle = .percent
        // The percent pattern of the region with `#` for the number, in any script of digits.
        let one = number.string(from: 1) ?? "1"
        let percentPattern = (percent.string(from: 0.01) ?? "1%").replacingOccurrences(of: one, with: "#")
        var grouping = number.usesGroupingSeparator ? "\(number.groupingSize)" : "0"
        if number.usesGroupingSeparator && number.secondaryGroupingSize > 0 && number.secondaryGroupingSize != number.groupingSize {
            grouping += ";\(number.secondaryGroupingSize)"
        }

        let dates = DateFormatter()
        dates.locale = locale
        // Core counts in the Gregorian calendar.
        dates.calendar = Calendar(identifier: .gregorian)
        func pattern(_ date: DateFormatter.Style, _ time: DateFormatter.Style) -> String {
            dates.dateStyle = date
            dates.timeStyle = time
            return dates.dateFormat
        }
        // Foundation's list starts at Sunday, the wire's at Monday.
        let weekdays: [String] = dates.shortWeekdaySymbols
        // `firstWeekday`: 1 is Sunday; the wire: 1 is Monday.
        let firstWeekday = (locale.calendar.firstWeekday + 5) % 7 + 1

        let lines: [(String, [String])] = [
            ("id", [String(locale.identifier.prefix { $0 != "@" })]),
            ("decimal", [number.decimalSeparator]),
            ("group", [number.groupingSeparator]),
            ("grouping", [grouping]),
            ("minus", [number.minusSign]),
            ("percent", [percentPattern]),
            ("date_short", [pattern(.short, .none)]),
            ("date_medium", [pattern(.medium, .none)]),
            ("time", [pattern(.none, .short)]),
            ("am", [dates.amSymbol]),
            ("pm", [dates.pmSymbol]),
            ("months", dates.monthSymbols),
            ("months_short", dates.shortMonthSymbols),
            ("weekdays_short", Array(weekdays.dropFirst() + weekdays.prefix(1))),
            ("first_weekday", ["\(firstWeekday)"]),
            ("offset_min", ["\(zone.secondsFromGMT() / 60)"]),
        ]
        return lines.map { key, values in ([key] + values).joined(separator: "\t") }.joined(separator: "\n")
    }
}

/// The bytes of the last answer of `boink_host_region`, for the engine to copy.
private var regionAnswer = UnsafeMutableBufferPointer<UInt8>(start: nil, count: 0)

@_cdecl("boink_host_region")
public func boinkHostRegion(_ len: UnsafeMutablePointer<Int>) -> UnsafePointer<UInt8> {
    let bytes = Array(RegionFormats.current().utf8)
    regionAnswer.deallocate()
    regionAnswer = .allocate(capacity: bytes.count)
    _ = regionAnswer.initialize(from: bytes)
    len.pointee = bytes.count
    return UnsafePointer(regionAnswer.baseAddress!)
}

extension Host {
    /// A change of the settings tells the `<boink:region>` subscriptions, between turns.
    func watchRegion() {
        for name in [NSLocale.currentLocaleDidChangeNotification, Notification.Name.NSSystemTimeZoneDidChange] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.drain() }
        }
    }

    /// Tell each `<boink:region>` subscription the region when it differs from what it was told
    /// last (the first time always), one turn each. A subscription whose block is gone is dropped.
    func reportRegions() {
        if regions.isEmpty { return }
        let now = RegionFormats.current()
        for key in regions.keys.sorted() where !halted && regions[key] != nil && regions[key] != now {
            regions[key] = now
            let block = key.block, index = key.index
            let data = Array(now.utf8)
            let ran = turn(.timer) { data.withUnsafeBufferPointer { boink_engine_fire(block, index, $0.baseAddress, $0.count) } }
            if ran == 0 { regions.removeValue(forKey: key) }
        }
    }
}
