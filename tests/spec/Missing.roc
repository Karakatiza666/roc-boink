import playwright.Playwright

## The steps of the web spec runner (`web.roc`, docs/BOINK_SPECS.md 6) that
## roc-playwright 0.15.1 has no call for. Each is JavaScript in the page
## through `Playwright.evaluate!`, and each says the call it stands in for.
## A function goes when a roc-playwright release has its call; nothing here
## goes upstream without the user's approval (BOINK_SPECS Q3).
##
## roc-playwright has no call that runs JavaScript on the element a selector
## names (Playwright's `locator.evaluate`), and page JavaScript cannot use
## Playwright's selector engines (`role=`, `internal:label=`). So `on!` finds
## the element with Playwright and gives it to JavaScript: it numbers every
## element under `#app` (`data-spec-at`), reads the number of the one the
## selector names with `attribute!` (strict: one match), takes the numbers
## away, and runs the script on that element. The numbers are on the page
## only between two updates, so the render law never sees them.
Missing :: [].{

	## Run `script`, a JavaScript function of the element that returns a
	## string, on the one element `selector` names. Stands in for
	## `Element.evaluate!` (Playwright `locator.evaluate`).
	on! = |page, selector, script| {
		_ = page.evaluate!("(() => { window.__specAll = [...document.querySelectorAll('#app *')]; window.__specAll.forEach((e, i) => e.setAttribute('data-spec-at', String(i))); return '' })()")
		at = page.find(selector).attribute!("data-spec-at")
		untag = "window.__specAll.forEach((e) => e.removeAttribute('data-spec-at'))"
		match at {
			Ok(i) => page.evaluate!("(() => { const el = window.__specAll[${i}]; ${untag}; window.__specAll = null; return String((${script})(el)) })()").map_err(Str.inspect)
			Err(e) => {
				_ = page.evaluate!("(() => { ${untag}; window.__specAll = null; return '' })()")
				Err(Str.inspect(e))
			}
		}
	}

	## `on!` for a CSS locator: page JavaScript finds the element itself
	## (`querySelectorAll` under `#app`, as Playwright's `#app >> css=`; one
	## match, or the match `nth`), so the page gets no numbers. The typed
	## checks use it: they run while animation events update the app, and
	## numbers on the page during an update would break its render law.
	on_css! = |page, css, nth, script| {
		k = match nth {
			Unique => "-1"
			Nth(n) => n.to_str()
		}
		js = "(() => { const all = document.querySelector('#app').querySelectorAll(${json(css)}); const k = ${k}; if (k < 0 && all.length !== 1) return 'E' + (all.length === 0 ? 'no element matches' : all.length + ' elements match; add :nth K'); const el = k < 0 ? all[0] : all[k]; if (!el) return 'Eno match ' + k + ' (zero-based): ' + all.length + ' element(s) match'; return 'V' + String((${script})(el)) })()"
		got = page.evaluate!(js).map_err(Str.inspect)?
		if (got.starts_with("V")) Ok(got.drop_prefix("V")) else Err(got.drop_prefix("E"))
	}

	## Give the element the focus. Stands in for `Element.focus!`
	## (Playwright `locator.focus`).
	focus! = |page, selector| Missing.ok!(page, selector, "(el) => (el.focus(), '')")

	## Take the focus from the element when it has it. Stands in for
	## `Element.blur!` (Playwright `locator.blur`).
	blur! = |page, selector| Missing.ok!(page, selector, "(el) => (el.blur(), '')")

	## Whether the element has the focus. Stands in for the claim
	## `Element.is_focused` (Playwright `toBeFocused`).
	is_focused! = |page, selector| {
		got = Missing.on!(page, selector, "(el) => document.activeElement === el")?
		if (got == "true") Ok({}) else Err("it does not have the focus")
	}

	## Choose the option whose value or text is `want`, then fire `input` and
	## `change`. Stands in for `Element.select_option!` (Playwright
	## `locator.selectOption`).
	select_option! = |page, selector, want| {
		js = "(el) => { if (el.tagName !== 'SELECT') return 'select-option needs a <select>, got <' + el.tagName.toLowerCase() + '>'; const w = ${json(want)}; const n = (s) => s.replace(/\\s+/g, ' ').trim(); const o = [...el.options].find((o) => o.value === w || n(o.text) === n(w)); if (!o) return 'no option ' + JSON.stringify(w); el.value = o.value; el.dispatchEvent(new Event('input', { bubbles: true })); el.dispatchEvent(new Event('change', { bubbles: true })); return '' }"
		Missing.ok!(page, selector, js)
	}

	## Fire `submit` on the element's form (a submit event, not a page
	## load). Stands in for `Element.dispatch_event!` (Playwright
	## `locator.dispatchEvent`).
	submit! = |page, selector| Missing.ok!(page, selector, "(el) => { const f = el.closest('form'); if (!f) return 'the element is not in a form'; f.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true })); return '' }")

	## A `pointerdown` at the middle of the element, without the rest of a
	## click. Stands in for `Element.dispatch_event!` (Playwright
	## `locator.dispatchEvent`).
	pointer_down! = |page, selector| Missing.ok!(page, selector, "(el) => { const r = el.getBoundingClientRect(); el.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true, cancelable: true, clientX: r.left + r.width / 2, clientY: r.top + r.height / 2 })); return '' }")

	## A `pointerup` at the middle of the element, as `pointer_down!`.
	pointer_up! = |page, selector| Missing.ok!(page, selector, "(el) => { const r = el.getBoundingClientRect(); el.dispatchEvent(new PointerEvent('pointerup', { bubbles: true, cancelable: true, clientX: r.left + r.width / 2, clientY: r.top + r.height / 2 })); return '' }")

	## A key press with the options of row KE0 (`:code`, `:composing`, `:altgraph`): a
	## synthetic `keydown`, then a `keyup`, with the key text exactly as written (no Shift
	## for an upper-case letter), at the element (it takes the focus first, as Playwright's
	## `locator.press`) or, with no selector, at the focused element. `init` is the
	## JavaScript `KeyboardEventInit` without the modifiers; `mods` holds `primary`,
	## `ctrl`, `alt`, `shift`, `meta` as booleans. `primary` is `metaKey` on an Apple
	## platform (`navigator.platform`, MDN's test for the shortcut key), else `ctrlKey`.
	## A synthetic key event has no default action. Stands in for Playwright's
	## `locator.dispatchEvent('keydown', init)`, which roc-playwright 0.15.1 has not.
	key! = |page, selector, init, mods| {
		fire = "(el) => { const m = ${mods}; const apple = /^(Mac|iPhone|iPad|iPod)/i.test(navigator.platform); const at = { ...${init}, ctrlKey: m.ctrl || (m.primary && !apple), metaKey: m.meta || (m.primary && apple), shiftKey: m.shift, altKey: m.alt, bubbles: true, cancelable: true, composed: true }; el.dispatchEvent(new KeyboardEvent('keydown', at)); el.dispatchEvent(new KeyboardEvent('keyup', at)); return '' }"
		match selector {
			Ok(sel) => Missing.ok!(page, sel, "(el) => { el.focus(); return (${fire})(el) }")
			Err(Focused) => {
				why = page.evaluate!("(() => (${fire})(document.activeElement ?? document.body))()").map_err(Str.inspect)?
				if (why.is_empty()) Ok({}) else Err(why)
			}
		}
	}

	## A drop of files on the element (the `drop` step): `files` is a JavaScript array of
	## `[name, type, text]`. The element gets `dragenter`, `dragover` and `drop` at its
	## middle, each a `DragEvent` whose `DataTransfer` holds the files as `File`s. A
	## synthetic event has no default action, so on a file input whose `drop` was not
	## canceled the runner does what Chromium does for a file dropped there: the input
	## takes the files and fires `input` and `change`. Stands in for Playwright's
	## `locator.dispatchEvent('drop', { dataTransfer })` with a `DataTransfer` handle.
	drop! = |page, selector, files| Missing.ok!(page, selector, "(el) => { const dt = new DataTransfer(); for (const [n, t, x] of ${files}) dt.items.add(new File([x], n, { type: t })); const r = el.getBoundingClientRect(); const at = { bubbles: true, cancelable: true, composed: true, clientX: r.left + r.width / 2, clientY: r.top + r.height / 2, dataTransfer: dt }; el.dispatchEvent(new DragEvent('dragenter', at)); el.dispatchEvent(new DragEvent('dragover', at)); const kept = el.dispatchEvent(new DragEvent('drop', at)); if (kept && el.localName === 'input' && el.type === 'file') { el.files = dt.files; el.dispatchEvent(new Event('input', { bubbles: true, composed: true })); el.dispatchEvent(new Event('change', { bubbles: true })) } return '' }")

	## A drag with the mouse over the element (the host step `drag`, as the Blitz
	## harness's): from the fractions `fx, fy` of its box to `tx, ty` (they may lie outside
	## it), a move to the start, a press, four moves, a release. `on_el!` runs a script on
	## the element (`on!` or `on_css!`). Playwright's mouse (`mouse_move!`, `mouse_down!`,
	## `mouse_move_with_steps!`, `mouse_up!`), so the page gets trusted pointer events.
	drag! = |page, on_el!, fx, fy, tx, ty| {
		at = on_el!("(el) => { const r = el.getBoundingClientRect(); return [r.left + r.width * ${fx}, r.top + r.height * ${fy}, r.left + r.width * ${tx}, r.top + r.height * ${ty}].map(String).join(' ') }")?
		(x1, y1, x2, y2) = match at.split_on(" ").map(|v| F64.from_str(v) ?? 0) {
			[a, b, c, d] => (a, b, c, d)
			_ => return Err("no place for the drag: ${at}")
		}
		Playwright.mouse_move!(page, x1, y1).map_err(Str.inspect)?
		Playwright.mouse_down!(page).map_err(Str.inspect)?
		Playwright.mouse_move_with_steps!(page, x2, y2, 4).map_err(Str.inspect)?
		Playwright.mouse_up!(page).map_err(Str.inspect)
	}

	## The saves hook (the `expect-saved` step): runtime.js saves a file (`Ctx.save_file!`,
	## `save_copy!`) as a click on an `<a download>` whose `href` is a `blob:` URL. The hook
	## keeps each `Blob` given to `URL.createObjectURL` by its URL and takes such a click: it
	## records the save (`download`, the blob) and starts no download, as the macOS test host
	## records a save with no save panel. Installed after each page load; test-only, so it
	## adds nothing to a release page. roc-playwright has no download event (Playwright
	## `page.on('download')`).
	saves! = |page| {
		js = "(() => { if (window.__specSaves) return ''; const s = window.__specSaves = { list: [], blobs: new Map() }; const create = URL.createObjectURL; URL.createObjectURL = function (b) { const u = create.call(URL, b); s.blobs.set(u, b); return u }; const click = HTMLAnchorElement.prototype.click; HTMLAnchorElement.prototype.click = function () { const b = this.download && s.blobs.get(this.href); if (!b) return click.call(this); s.list.push([this.download, b]) }; return '' })()"
		_ = page.evaluate!(js).map_err(Str.inspect)?
		Ok({})
	}

	## The bytes of the last save to `name` are those of `want` (`expect-saved`), as the
	## native runner's check.
	saved! = |page, name, want| {
		js = "(async () => { const s = window.__specSaves; if (!s) return 'the page has no saves hook'; const n = ${json(name)}; const hit = s.list.filter((x) => x[0] === n).pop(); if (!hit) return 'no save to ' + JSON.stringify(n) + '; saved: ' + s.list.map((x) => JSON.stringify(x[0])).join(', '); const got = new Uint8Array(await hit[1].arrayBuffer()); const w = new TextEncoder().encode(${json(want)}); return got.length === w.length && got.every((b, i) => b === w[i]) ? '' : JSON.stringify(n) + ' has ' + JSON.stringify(new TextDecoder().decode(got)) })()"
		why = page.evaluate!(js).map_err(Str.inspect)?
		if (why.is_empty()) Ok({}) else Err(why)
	}

	## Check (`want` true) or uncheck a checkbox or radio button: when its state
	## differs, click it, as a browser does and as the native runner's `check`
	## does, so that the page gets `click`, `input` and `change`; an error when
	## the click left the state unchanged. roc-playwright's `check!` finds the
	## element with `querySelectorAll`, which cannot read the runner's Playwright
	## selectors (`#app >> css=...`), so this stands in for `check!` and
	## `uncheck!` (Playwright `locator.setChecked`).
	set_checked! = |page, selector, want| {
		w = if (want) "true" else "false"
		Missing.ok!(page, selector, "(el) => { if (el.tagName !== 'INPUT' || (el.type !== 'checkbox' && el.type !== 'radio')) return 'check needs a checkbox or radio button, got <' + el.tagName.toLowerCase() + '>'; if (!${w} && el.type === 'radio') return 'a radio button cannot be unchecked'; if (el.checked !== ${w}) el.click(); return el.checked === ${w} ? '' : 'the click did not change the checked state' }")
	}

	## A double click with the mouse at the middle of the element: Playwright's
	## `mouseClick` with `clickCount: 2` (two clicks, then `dblclick`), once the
	## element is scrolled into view and is itself at that point; then until the
	## page got the `dblclick`. Stands in for `Element.dblclick!` (Playwright
	## `locator.dblclick`).
	dblclick! = |page, selector| {
		at = Missing.on!(page, selector, "(el) => { const d = window.__specDblclicks ??= ((s) => (addEventListener('dblclick', () => s.n++, { capture: true }), s))({ n: 0 }); el.scrollIntoView({ block: 'center', inline: 'center' }); const r = el.getBoundingClientRect(); if (r.width === 0 || r.height === 0) return 'E the element is not visible'; const x = r.left + r.width / 2, y = r.top + r.height / 2; const hit = document.elementFromPoint(x, y); if (hit !== el && !el.contains(hit)) return 'E another element is at its middle: <' + (hit ? hit.tagName.toLowerCase() : 'none') + '>'; return [x, y, d.n].map(String).join(' ') }")?
		if at.starts_with("E ") {
			return Err(at.drop_prefix("E "))
		}
		(x, y, seen) = match at.split_on(" ") {
			[a, b, c] => (a, b, c)
			_ => return Err("no place for the double click: ${at}")
		}
		Missing.call!(page, "mouseClick", "{\"x\":${x},\"y\":${y},\"clickCount\":2}")?
		Missing.until!(page, "window.__specDblclicks.n > ${seen}", "the page got no dblclick (the Playwright call mouseClick)")
	}

	## Keep the element under `name` (`mark-node`). Stands in for
	## `Element.evaluate!`.
	mark! = |page, selector, name| Missing.ok!(page, selector, "(el) => { (window.__specMarks ??= {})[${json(name)}] = el; return '' }")

	## Whether the element is the one kept under `name` (`expect-same-node`).
	## Stands in for `Element.evaluate!`.
	same! = |page, selector, name| {
		got = Missing.on!(page, selector, "(el) => { const m = (window.__specMarks ?? {})[${json(name)}]; return m === undefined ? 'none' : m === el ? 'same' : 'other' }")?
		match got {
			"same" => Ok({})
			"none" => Err("no node is marked ${json(name)}")
			_ => Err("it is another element than the one marked ${json(name)}")
		}
	}

	## A script whose result is "" when it worked, else why not.
	ok! = |page, selector, script| {
		why = Missing.on!(page, selector, script)?
		if (why.is_empty()) Ok({}) else Err(why)
	}

	# ------------------------------------------------ calls of the Playwright protocol

	## Send one call of the Playwright protocol on the page's channel, on the
	## driver pipe the page value carries, without reading its answer. Stands
	## in for the Page calls roc-playwright 0.15.1 has no function for:
	## `setViewportSize` (Playwright `page.setViewportSize`), `emulateMedia`
	## (`page.emulateMedia`) and `mouseWheel` (`page.mouse.wheel`). The answer
	## carries the id `call_id`, not the one roc-playwright gives its own calls,
	## so its next read passes over it, as over an event; the caller then waits
	## in the page for the call's effect (`until!`), which also reports a call
	## the driver refused. The frame is roc-playwright's: a 32-bit
	## little-endian length, then the JSON.
	call! : Playwright.Page(e), Str, Str => Try({}, Str)
	call! = |page, method, params| {
		message = "{\"id\":${call_id.to_str()},\"guid\":${json(page.page_guid)},\"method\":${json(method)},\"params\":${params},\"metadata\":{}}".to_utf8()
		n = message.len()
		frame = [n, n // 256, n // 65536, n // 16777216].map(|b| (b % 256).to_u8_wrap()).concat(message)
		write! = page.context.browser.write_stdin!
		write!(frame).map_err(Str.inspect)
	}

	## Wait, up to 2 s of real time, until the JavaScript condition `cond`
	## holds in the page, then 50 ms more, so the events that follow the
	## change (`resize`, a media query's `change`) have run; else the error
	## `why`.
	until! = |page, cond, why| {
		js = "(async () => { for (let i = 0; i < 200; i++) { if (${cond}) { await new Promise((r) => (window.testClock?.realTimeout ?? setTimeout)(r, 50)); return '' } await new Promise((r) => (window.testClock?.realTimeout ?? setTimeout)(r, 10)) } return 'no' })()"
		got = page.evaluate!(js).map_err(Str.inspect)?
		if (got.is_empty()) Ok({}) else Err(why)
	}

	## The viewport W x H in CSS px (the `size` step). Stands in for
	## Playwright `page.setViewportSize`.
	viewport! = |page, width, height| {
		w = width.to_str()
		h = height.to_str()
		Missing.call!(page, "setViewportSize", "{\"viewportSize\":{\"width\":${w},\"height\":${h}}}")?
		Missing.until!(page, "innerWidth === ${w} && innerHeight === ${h}", "the viewport did not become ${w} x ${h} (the Playwright call setViewportSize)")
	}

	## Emulate one media feature (`scheme`, `motion`): `feature` is the
	## Playwright option (`colorScheme`, `reducedMotion`), `value` its value,
	## `query` the media query that then matches. Stands in for Playwright
	## `page.emulateMedia`.
	media! = |page, feature, value, query| {
		Missing.call!(page, "emulateMedia", "{${json(feature)}:${json(value)}}")?
		Missing.until!(page, "matchMedia(${json(query)}).matches", "the page does not match ${query} (the Playwright call emulateMedia)")
	}

	## The viewport and media of a new context (200 x 300 is parity.mjs's; these
	## are Playwright's defaults), for the next spec after one that changed them.
	reset! = |page| {
		Missing.viewport!(page, 1280, 720)?
		Missing.media!(page, "colorScheme", "light", "(prefers-color-scheme: light)")?
		Missing.media!(page, "reducedMotion", "no-preference", "(prefers-reduced-motion: no-preference)")
	}

	## A wheel of `dy` px (positive scrolls down) over the element, 10 px inside
	## its top left corner and inside the viewport (as parity.mjs), then until
	## the page's scroll offsets rest. `on_el!` runs a script on the element
	## (`on!` or `on_css!`). Stands in for Playwright `page.mouse.wheel`.
	wheel! = |page, on_el!, dy| {
		at = on_el!("(el) => { const w = window.__specWheels ??= ((s) => (addEventListener('wheel', () => s.n++, { capture: true, passive: true }), s))({ n: 0 }); const r = el.getBoundingClientRect(); return [Math.min(r.x + 10, innerWidth - 10), Math.max(Math.min(r.y + 10, innerHeight - 10), 10), w.n].map((v) => String(Math.round(v))).join(' ') }")?
		(x, y, seen) = match at.split_on(" ").map(|v| F64.from_str(v) ?? 0) {
			[a, b, c] => (a, b, c)
			_ => return Err("no place for the wheel: ${at}")
		}
		Playwright.mouse_move!(page, x, y).map_err(Str.inspect)?
		Missing.call!(page, "mouseWheel", "{\"deltaX\":0,\"deltaY\":${dy.to_str()}}")?
		Missing.until!(page, "window.__specWheels.n > ${F64.to_str(seen)}", "the page got no wheel event (the Playwright call mouseWheel)")?
		rest = "(async () => { let last = -1; for (let i = 0; i < 100; i++) { await new Promise((r) => (window.testClock?.realTimeout ?? setTimeout)(r, 30)); const y = scrollX + ' ' + scrollY; if (y === last) return ''; last = y } return 'the scroll did not rest in 3 s' })()"
		why = page.evaluate!(rest).map_err(Str.inspect)?
		if (why.is_empty()) Ok({}) else Err(why)
	}
}

## The id of the calls `Missing.call!` sends: not roc-playwright's (1000).
call_id : U64
call_id = 7001

## A JavaScript string literal.
json : Str -> Str
json = |s| {
	escaped = s.replace_each("\\", "\\\\").replace_each("\"", "\\\"").replace_each("\n", "\\n").replace_each("\r", "\\r").replace_each("\t", "\\t").replace_each("\u(2028)", "\\u2028").replace_each("\u(2029)", "\\u2029")
	"\"${escaped}\""
}
