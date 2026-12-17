; Upstream's search-select.scm (roc-native-macos examples/contacts/tests/specs): filling the
; search field filters the rows, selecting a match opens that contact's detail pane. Upstream
; ends on an `expect-dump` of the laid-out window; here the checks are the table's counts
; (WN: `expect-rows` is `numberOfRows`, the whole list; C2: `expect-views` is the cell views
; the table holds, so only the rows in sight have one) and the rows by their text. Contact i
; (0 based) is named "FIRST LAST" with FIRST by i % 10 and LAST by (i / 10) % 10, and has the
; e-mail FIRST.LAST<i>@example.com, so "Ada" matches i = 0, 10, 20, ... (1000 contacts).
; `scroll LIST FIRST COUNT` scrolls the table to row FIRST; the host then asks the engine for the
; rows it sees (the Linux test host has no table: it mounts FIRST to FIRST + COUNT). The `onrange`
; status text gives the first row in view; the button scrolls to the selected contact
; (`ctx.scroll_to!`, a key, centered).
(test "search-select"
  (setup
    (app "examples/macos/contacts_tpl/app.roc" macos))
  (steps
    (expect-visible (text "10000 of 10000 contacts"))
    (expect-visible (text "No contact selected"))
    (expect-visible (text "From row 1 of 10000"))
    (only macos (expect-rows (css "list") 10000))
    (only macos (expect-views (css "list") 1 40))
    (expect-visible (text "Ada.Hopper0@example.com"))
    (fill (css "text-field") "Ada")
    (expect-visible (text "1000 of 10000 contacts"))
    (expect-visible (text "From row 1 of 1000"))
    (only macos (expect-rows (css "list") 1000))
    (only macos (expect-views (css "list") 1 40))
    (expect-visible (text "Ada.Knuth10@example.com"))
    (click (role listitem :name "Ada Knuth Ada.Knuth10@example.com"))
    (expect-absent (text "No contact selected"))
    (expect-count (text "Ada.Knuth10@example.com") 2)
    (only macos (scroll (css "list") 500 17))
    (expect-visible (text "From row 501 of 1000"))
    (only macos (expect-rows (css "list") 1000))
    (only macos (expect-views (css "list") 1 40))
    (expect-visible (text "Ada.Hopper5000@example.com"))
    (expect-count (text "Ada.Knuth10@example.com") 1)
    (click (role button :name "Show the selected contact"))
    (expect-visible (text "From row 1 of 1000"))
    (expect-count (text "Ada.Knuth10@example.com") 2)
    (only macos (scroll (css "list") 0 17))
    (expect-count (text "Ada.Knuth10@example.com") 2)
    (fill (css "text-field" :nth 0) "")
    (expect-visible (text "10000 of 10000 contacts"))
    (only macos (expect-rows (css "list") 10000))
    (only macos (expect-views (css "list") 1 40))))
