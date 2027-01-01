; Core Region on macOS (design 0010, MV-SV19): `<boink:region>` tells the region at mount and on
; each change, `Region.current!` (kind 200) reads it, and an unmounted subscription hears
; nothing. A test build has three fixture regions (engine/svc_region.zig), `en_US` at the start.
(test "Region: the formats of the user's region, at mount and on each change"
  (setup
    (app "examples/macos/region/app.roc" macos))
  (steps
    (expect-visible (text "en_US: 1 reports"))
    (expect-visible (text "1,234.57 | 25.6% | 3.5 MB"))
    (expect-visible (text "5/3/28 | May 3, 2028 | 2:05 PM"))
    (expect-visible (text "11/14/23 5:13 PM"))
    (click (role button :name "Ask"))
    (expect-visible (text "asked en_US -1,234,567"))
    (host-event "region" "de_DE")
    (expect-visible (text "de_DE: 2 reports"))
    (expect-visible (text "1.234,57 | 25,6 % | 3,5 MB"))
    (expect-visible (text "03.05.28 | 03.05.2028 | 14:05"))
    (expect-visible (text "14.11.23 23:13"))
    (host-event "region" "de_DE")
    (expect-visible (text "de_DE: 2 reports"))
    (host-event "region" "ja_JP")
    (expect-visible (text "ja_JP: 3 reports"))
    (expect-visible (text "2028/05/03 | 2028年5月3日 | 14:05"))
    (expect-visible (text "2023/11/15 7:13"))
    (click (role button :name "Watch"))
    (host-event "region" "en_US")
    (expect-visible (text "ja_JP: 3 reports"))
    (click (role button :name "Ask"))
    (expect-visible (text "asked en_US -1,234,567"))
    (click (role button :name "Watch"))
    (expect-visible (text "en_US: 4 reports"))
    (expect-law)))
