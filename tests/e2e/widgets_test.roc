# The `packages/ui` components on the web (examples/widgets; milestone M5 of the desktop
# platform, the same intents as tests/desktop/m5/ui-*.txt): the select (combobox) with keys,
# pointer and an outside click; the menu button; the modal dialog with its focus trap,
# Escape and the focus given back; the slider and the colour picker with pointer drags and
# keys; the tree view's keys; the table's sorting, column resizing and culled body; a toast.
# Real keyboard and mouse input (Playwright); the render law holds after every update. A
# closed popup, dialog or toast stays until its fade ended (step A10), so the checks that
# it is gone wait for it.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import Browser

focus_js = "document.activeElement ? document.activeElement.id : ''"
attr_js = |id, name| "document.getElementById('${id}')?.getAttribute('${name}')"
text_js = |sel| "document.querySelector('${sel}')?.textContent"
status_js = text_js("#status")
count_js = |sel| "document.querySelectorAll('${sel}').length"
# Two JS expressions, as "A B".
js_and = |a, b| "(${a}) + ' ' + (${b})"

main! = |_args| {
	{ browser, page } = Browser.open!("widgets", "#fruit-button")?
	key! = |k| page.key_press_targetless!(k, [])

	# Select: click opens, arrows and Home move, Enter chooses; a letter jumps; a click on
	# an option chooses; a click outside closes.
	page.find("#fruit-button").click!()?
	wait_eq!(page, attr_js("fruit-button", "aria-expanded"), "true", SelectOpen, 40)?
	wait_eq!(page, focus_js, "fruit-button", SelectFocus, 40)?
	expect_eq!(page, attr_js("fruit-button", "aria-activedescendant"), "fruit-opt-pear", SelectActive)?
	key!(ArrowDown)?
	expect_eq!(page, attr_js("fruit-button", "aria-activedescendant"), "fruit-opt-plum", SelectDown)?
	key!(Home)?
	key!(ArrowDown)?
	key!(ArrowDown)?
	key!(Enter)?
	wait_eq!(page, text_js("#fruit-button"), "Cherry", SelectChose, 40)?
	wait_eq!(page, count_js("#fruit-list"), "0", SelectClosed, 40)?
	key!(ArrowDown)?
	key!(KeyB)?
	key!(Space)?
	wait_eq!(page, text_js("#fruit-button"), "Banana", SelectLetter, 40)?
	page.find("#fruit-button").click!()?
	page.find("#fruit-opt-apple").click!()?
	wait_eq!(page, js_and(text_js("#fruit-button"), focus_js), "Apple fruit-button", SelectClick, 40)?
	page.find("#fruit-button").click!()?
	page.mouse_move!(600.0, 650.0)?
	page.mouse_down!()?
	page.mouse_up!()?
	wait_eq!(page, count_js("#fruit-list"), "0", SelectOutside, 40)?

	# Menu: Enter on the button opens and focuses the menu; arrows wrap; Enter acts and
	# gives the focus back; Escape closes.
	_ = Browser.eval!(page, "document.getElementById('file-button').focus()")?
	key!(Enter)?
	wait_eq!(page, focus_js, "file-list", MenuFocus, 40)?
	key!(ArrowUp)?
	expect_eq!(page, attr_js("file-list", "aria-activedescendant"), "file-item-3", MenuWrap)?
	key!(ArrowDown)?
	key!(ArrowDown)?
	key!(Enter)?
	wait_eq!(page, status_js, "fruit apple; volume 40; color #3366cc; file ; open", MenuAct, 40)?
	wait_eq!(page, focus_js, "file-button", MenuBack, 40)?
	key!(ArrowDown)?
	wait_eq!(page, focus_js, "file-list", MenuDown, 40)?
	key!(Escape)?
	wait_eq!(page, js_and(focus_js, count_js("#file-list")), "file-button 0", MenuEscape, 40)?

	# Toast: the menu's Save shows one; its close button removes it after its fade.
	page.find("#file-button").click!()?
	wait_eq!(page, focus_js, "file-list", ToastMenu, 40)?
	page.find("#file-item-2").click!()?
	wait_eq!(page, js_and(text_js("#toasts-0"), attr_js("toasts", "role")), "Saved status", ToastShown, 40)?
	page.find("#toasts-0 .ui-toast-close").click!()?
	wait_eq!(page, count_js(".ui-toast"), "0", ToastClosed, 40)?

	# Dialog: the first field gets the focus; Tab and Shift+Tab wrap inside; Escape closes and
	# gives the focus back; OK acts.
	page.find("#open-dialog").click!()?
	wait_eq!(page, focus_js, "dlg-name", DialogFocus, 40)?
	page.find("#dlg-name").fill!("bob")?
	key!(Tab)?
	key!(Tab)?
	wait_eq!(page, focus_js, "dlg-ok", DialogTab, 40)?
	key!(Tab)?
	wait_eq!(page, focus_js, "dlg-name", DialogWrap, 40)?
	page.key_press_targetless!(Tab, [Shift])?
	wait_eq!(page, focus_js, "dlg-ok", DialogWrapBack, 40)?
	key!(Escape)?
	wait_eq!(page, js_and(focus_js, count_js("#dlg")), "open-dialog 0", DialogEscape, 40)?
	key!(Enter)?
	wait_eq!(page, focus_js, "dlg-name", DialogAgain, 40)?
	page.find("#dlg-ok").click!()?
	wait_eq!(page, status_js, "fruit apple; volume 40; color #3366cc; file ; renamed bob", DialogOk, 40)?
	wait_eq!(page, focus_js, "open-dialog", DialogOkBack, 40)?

	# Slider: a pointer down at 75%, keys, a drag to 10%.
	vol = page.bounding_box!("#volume")?
	page.mouse_move!(vol.x + vol.width * 0.75, vol.y + vol.height / 2.0)?
	page.mouse_down!()?
	page.mouse_up!()?
	wait_eq!(page, attr_js("volume", "aria-valuenow"), "75", SliderDown, 40)?
	key!(ArrowLeft)?
	wait_eq!(page, text_js("#volume-out"), "70", SliderKey, 40)?
	page.mouse_move!(vol.x + vol.width * 0.5, vol.y + vol.height / 2.0)?
	page.mouse_down!()?
	page.mouse_move_with_steps!(vol.x + vol.width * 0.1, vol.y + vol.height / 2.0, 4)?
	page.mouse_up!()?
	wait_eq!(page, js_and(text_js("#volume-out"), count_js(".ui-drag-layer")), "10 0", SliderDrag, 40)?

	# Colour picker: a drag past the area's top right corner (clamped), the hex field.
	area = page.bounding_box!("#color-area")?
	page.mouse_move!(area.x + area.width / 2.0, area.y + area.height / 2.0)?
	page.mouse_down!()?
	page.mouse_move_with_steps!(area.x + area.width + 20.0, area.y - 20.0, 4)?
	page.mouse_up!()?
	wait_eq!(page, "document.getElementById('color-hex').value", "#0055ff", ColorArea, 40)?
	page.find("#color-hex").fill!("#ff8800")?
	wait_eq!(page, attr_js("color-hue", "aria-valuenow"), "32", ColorHex, 40)?

	# Tree: a click selects; Right expands and enters, Enter selects, Left goes back up.
	page.find("#files-node-src").click!()?
	key!(ArrowRight)?
	key!(ArrowRight)?
	key!(ArrowDown)?
	key!(ArrowRight)?
	key!(ArrowRight)?
	key!(Enter)?
	wait_eq!(page, js_and(attr_js("files", "aria-activedescendant"), attr_js("files-node-util", "aria-level")), "files-node-util 3", TreeKeys, 40)?
	expect_eq!(page, status_js, "fruit apple; volume 10; color #ff8800; file util; renamed bob", TreeSelect)?
	key!(ArrowLeft)?
	key!(ArrowLeft)?
	wait_eq!(page, count_js("#files-node-util"), "0", TreeCollapse, 40)?

	# Table: sort by age, then descending; resize the name column by a drag; the body culls.
	expect_eq!(page, attr_js("people", "aria-rowcount"), "1001", RowCount)?
	page.find("#people-sort-1").click!()?
	wait_eq!(page, text_js("#people-body .ui-tr:nth-child(4)"), "Chen 5020Oslo", SortAsc, 40)?
	page.find("#people-sort-1").click!()?
	wait_eq!(page, js_and(text_js("#people-body .ui-tr:nth-child(3)"), "document.querySelectorAll('#people [role=columnheader]')[1].getAttribute('aria-sort')"), "Fay 95769Pune descending", SortDesc, 40)?
	handle = page.bounding_box!("#people-resize-0")?
	page.mouse_move!(handle.x + handle.width / 2.0, handle.y + handle.height / 2.0)?
	page.mouse_down!()?
	page.mouse_move_with_steps!(handle.x + handle.width / 2.0 - 63.0, handle.y + handle.height / 2.0, 4)?
	page.mouse_up!()?
	wait_eq!(page, attr_js("people-resize-0", "aria-valuenow"), "117", Resize, 40)?
	expect_eq!(page, "Math.round(document.querySelector('#people-body .ui-tr:nth-child(3) .ui-td').getBoundingClientRect().width)", "117", ResizedCell)?
	expect_eq!(page, count_js("#people-body [role=row]"), "11", Culled)?

	law = Browser.law!(page)?
	if !law.starts_with("ok ") {
		Err(RenderLaw(law))
	}?
	browser.close!()?
	Ok({})
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}

wait_eq! = |page, js, want, label, tries| {
	got = Browser.eval!(page, js)?
	if got == want {
		Ok({})
	} else if tries == 0 {
		Err(Mismatch(label, got))
	} else {
		Sleep.millis!(50)?
		wait_eq!(page, js, want, label, tries - 1)
	}
}
