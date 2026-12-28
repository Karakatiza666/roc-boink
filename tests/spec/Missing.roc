import playwright.Playwright

## The steps of the web spec runner (`web.roc`, docs/BOINK_SPECS.md 6) that
## roc-playwright 0.15.1 has no call for. Each is JavaScript in the page
## through `Playwright.evaluate!`, and each says the call it stands in for.
## A function goes when a roc-playwright release has its call; nothing here
## goes upstream without the user's approval (BOINK_SPECS Q3).
##
## roc-playwright has no call that runs JavaScript on the element a selector
## names (Playwright's `locator.evaluate`), and page JavaScript cannot use
## Playwright's selector engines (`role=`, `internal:label=`). So `on!` sends
## the protocol call `evalOnSelectorAll` itself (`request!`): Playwright finds
## the elements with its engines in the page's main world and runs the script
## on them in the same call. Nothing is written to the page, so the render law
## sees only what the app wrote (BOINK_CONSOLIDATE LW1: the runner's old
## numbers on the elements were in the DOM when an app update came between
## two round trips, and the law recorded them).
Missing :: [].{

	## Run `script`, a JavaScript function of the element that returns a
	## string, on the one element `selector` names. Stands in for
	## `Element.evaluate!` (Playwright `locator.evaluate`).
	##
	## First it waits, as Playwright's `locator.evaluate` does, until the selector
	## matches (`wait_for!`, strict: one match, up to the page timeout, with
	## Playwright's error text). Then `evalOnSelectorAll` runs the script, and its
	## count check decides: when an update took the element away or added a match
	## after the wait, `on!` fails with the count and the selector, with no retry.
	## A script that throws gives its message.
	on! = |page, selector, script| {
		page.find(selector).wait_for!(Attached).map_err(Str.inspect)?
		sel = json(selector)
		run = "(els) => { if (els.length !== 1) return 'E' + els.length + ' elements match ' + ${sel} + ' (one did when the wait ended)'; try { return 'V' + String((${script})(els[0])) } catch (e) { return 'E' + (e instanceof Error ? e.message : String(e)) } }"
		got = Missing.request!(page, page.frame_guid, "evalOnSelectorAll", "{\"selector\":${sel},\"expression\":${json(run)},\"isFunction\":true,\"arg\":{\"value\":{\"v\":\"undefined\"},\"handles\":[]}}")?
		if got.starts_with("V") {
			Ok(got.drop_prefix("V"))
		} else if got.starts_with("E") {
			Err(got.drop_prefix("E"))
		} else {
			Err("the Playwright call evalOnSelectorAll (the protocol of Playwright 1.64) gave no string")
		}
	}

	## `on!` for a CSS locator: page JavaScript finds the element itself
	## (`querySelectorAll` under `#app`, as Playwright's `#app >> css=`; one
	## match, or the match `nth`), in one call of the page, with no wait for
	## the element. The typed checks use it, as the Blitz harness's checks: the
	## element is there or the check fails.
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

	## Choose the option whose value or text is `want` (in a `select multiple`, toggle it, as a
	## Control-click does), then fire `input` and `change`. Stands in for
	## `Element.select_option!` (Playwright `locator.selectOption`).
	select_option! = |page, selector, want| {
		js = "(el) => { if (el.tagName !== 'SELECT') return 'select-option needs a <select>, got <' + el.tagName.toLowerCase() + '>'; const w = ${json(want)}; const n = (s) => s.replace(/\\s+/g, ' ').trim(); const o = [...el.options].find((o) => o.value === w || n(o.text) === n(w)); if (!o) return 'no option ' + JSON.stringify(w); if (el.multiple) o.selected = !o.selected; else el.value = o.value; el.dispatchEvent(new Event('input', { bubbles: true })); el.dispatchEvent(new Event('change', { bubbles: true })); return '' }"
		Missing.ok!(page, selector, js)
	}

	## Fire `submit` on the element's form (a submit event, not a page
	## load). Stands in for `Element.dispatch_event!` (Playwright
	## `locator.dispatchEvent`).
	submit! = |page, selector| Missing.ok!(page, selector, "(el) => { const f = el.closest('form'); if (!f) return 'the element is not in a form'; f.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true })); return '' }")

	## A pointer step with options, a `context-click`, a `long-press` or a `pointer-cancel` with
	## no capture (EV2, docs/BOINK_SPECS.md 3.1): synthetic `PointerEvent`s and `WheelEvent`s at
	## the middle of the element (`on_el!` runs a script on it), as the native runner sends them:
	## a press, a context menu of the secondary button, a release, then the `click` (`:clicks`)
	## or the `auxclick` of another button; a finger enters and leaves the elements around it
	## (no hover: the runtime drops them). The pointer id is `:id`, else 1 for the mouse, 2 for a
	## pen, 3 for a finger; the pressure `:pressure`, else 0.5 while a button is down and 0
	## after. `Primary` is Command on an Apple platform, else Control. A long press is `hold`,
	## the runner's wait, then `lift`, which clicks when the wait was under 500 ms. `opts` is a
	## JavaScript object (`act`, `button`, `mods`, `kind`, `pressure`, `clicks`, `id`, `zoom`,
	## `ms`, `dy`).
	## Stands in for Playwright's `locator.dispatchEvent`, which roc-playwright 0.15.1 has not,
	## and for the touch screen and pen a browser context of the runner has not.
	pointer! = |on_el!, opts| {
		script = "(el) => { const o = ${opts}; el.scrollIntoView({ block: 'nearest', inline: 'nearest' }); const r = el.getBoundingClientRect(); const B = { auto: 0, primary: 0, middle: 1, secondary: 2, back: 3, forward: 4 }[o.button]; const bit = [1, 4, 2, 8, 16][B]; const apple = /^(Mac|iPhone|iPad|iPod)/i.test(navigator.platform); const m = (n) => o.mods.includes(n); const at = { bubbles: true, cancelable: true, composed: true, clientX: r.left + r.width / 2, clientY: r.top + r.height / 2, pointerId: o.id || { mouse: 1, pen: 2, touch: 3 }[o.kind], pointerType: o.kind, isPrimary: true, width: 1, height: 1, ctrlKey: m('Control') || (m('Primary') && !apple), metaKey: m('Meta') || (m('Primary') && apple), shiftKey: m('Shift'), altKey: m('Alt') }; const fire = (t, f, n = el) => n.dispatchEvent(new (t === 'wheel' ? WheelEvent : PointerEvent)(t, { ...at, ...f })); const chain = []; for (let n = el; n; n = n.parentElement) chain.unshift(n); const hover = (t) => o.kind === 'touch' && (t === 'pointerenter' ? chain : [...chain].reverse()).forEach((n) => fire(t, { bubbles: false, button: -1 }, n)); const down = () => fire('pointerdown', { button: B, buttons: bit, pressure: o.pressure ?? 0.5 }); const up = () => fire('pointerup', { button: B, buttons: 0, pressure: o.pressure ?? 0 }); if (o.act === 'down') down(); else if (o.act === 'up') up(); else if (o.act === 'move') fire('pointermove', { button: -1, buttons: 0, pressure: o.pressure ?? 0 }); else if (o.act === 'cancel') fire('pointercancel', { button: -1, buttons: 0, pressure: 0 }); else if (o.act === 'wheel') fire('wheel', { deltaY: o.dy, ctrlKey: at.ctrlKey || o.zoom }); else if (o.act === 'hold') { hover('pointerenter'); down() } else if (o.act === 'lift') { up(); if (o.ms < 500) fire('click', { detail: 1, button: 0, pressure: 0 }); hover('pointerleave') } else { hover('pointerenter'); down(); if (B === 2) fire('contextmenu', { button: 2, buttons: 2, pressure: 0 }); up(); fire(B === 0 ? 'click' : 'auxclick', { detail: o.clicks || 1, button: B, pressure: 0 }); hover('pointerleave') } return '' }"
		why = on_el!(script)?
		if (why.is_empty()) Ok({}) else Err(why)
	}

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

	## The raw calls of the Playwright protocol below are those of the driver
	## roc-playwright 0.15.1 speaks, Playwright 1.64 (tools/playwright): Page
	## `setViewportSize`, `emulateMedia`, `mouseWheel` and `mouseClick`
	## (`call!`), and Page `addInitScript` (`init_script!`) and Frame
	## `evalOnSelectorAll` (`on!`), whose answers `request!` reads. A driver
	## that does not know a call, or a call whose shape changed, gives an error
	## answer: `request!` fails with it at once, naming the call and the
	## Playwright version, and the callers of `call!` wait in the page for the
	## call's effect (`until!`). There is no fallback: a runner that wrote
	## into the page would break the render law (BOINK_CONSOLIDATE LW1).

	## Send one call of the Playwright protocol on the page's channel, on the
	## driver pipe the page value carries, without reading its answer. Stands
	## in for the Page calls roc-playwright 0.15.1 has no function for:
	## `setViewportSize` (Playwright `page.setViewportSize`), `emulateMedia`
	## (`page.emulateMedia`) and `mouseWheel` (`page.mouse.wheel`). The answer
	## carries the id `call_id`, not the one roc-playwright gives its own calls,
	## so its next read passes over it, as over an event; the caller then waits
	## in the page for the call's effect (`until!`), which also reports a call
	## the driver refused.
	call! : Playwright.Page(e), Str, Str => Try({}, Str)
	call! = |page, method, params| Missing.send!(page, call_id, page.page_guid, method, params)

	## One `evalOnSelectorAll` on the page's `html` element, which every
	## document has: a driver without the call `on!` needs fails here, at the
	## start of a run, naming the call.
	check_calls! : Playwright.Page(e) => Try({}, Str)
	check_calls! = |page| {
		got = Missing.request!(page, page.frame_guid, "evalOnSelectorAll", "{\"selector\":\"html\",\"expression\":\"(els) => String(els.length)\",\"isFunction\":true,\"arg\":{\"value\":{\"v\":\"undefined\"},\"handles\":[]}}")?
		if (got == "1") Ok({}) else Err("the Playwright call evalOnSelectorAll found ${got} html elements, not 1")
	}

	## Add `source` to the init scripts of the page: it runs in each document the
	## page loads from now on, before the document's own scripts. Stands in for
	## Playwright `page.addInitScript`; its answer is read, so the script is in
	## place before the next navigation.
	init_script! : Playwright.Page(e), Str => Try({}, Str)
	init_script! = |page, source| Missing.request!(page, page.page_guid, "addInitScript", "{\"source\":${json(source)}}").map_ok(|_| {})

	## Send one call to the protocol object `guid` (the page's or its main
	## frame's) with the id `id`. The frame is roc-playwright's: a 32-bit
	## little-endian length, then the JSON.
	send! : Playwright.Page(e), U64, Str, Str, Str => Try({}, Str)
	send! = |page, id, guid, method, params| {
		message = "{\"id\":${id.to_str()},\"guid\":${json(guid)},\"method\":${json(method)},\"params\":${params},\"metadata\":{}}".to_utf8()
		n = message.len()
		frame = [n, n // 256, n // 65536, n // 16777216].map(|b| (b % 256).to_u8_wrap()).concat(message)
		write! = page.context.browser.write_stdin!
		write!(frame).map_err(Str.inspect)
	}

	## Send one call of the Playwright protocol to the object `guid` and read its
	## answer, as roc-playwright reads its own: the messages before it (events,
	## the answers of `call!`) are passed over, and after it the pipe is read on
	## to the end of the message its bytes stop in, so the next read starts at a
	## message. The answer is the string the call gave (`result.value.s`), or ""
	## for a call that gives nothing; an error answer, or one that does not
	## parse, fails naming the call and the Playwright version. The spec runner
	## holds no routes (`with_routes!`), so no message passed over needs an
	## answer.
	request! : Playwright.Page(e), Str, Str, Str => Try(Str, Str)
	request! = |page, guid, method, params| {
		Missing.send!(page, request_id, guid, method, params)?
		read_chunk! = page.context.browser.read_chunk!
		read! = |{}| read_chunk!({}).map_err(Str.inspect)
		var $pending = []
		var $left = 100000.U64
		while $left > 0 {
			$left = $left - 1
			{ message, rest } = message!(read!, $pending)?
			$pending = rest
			if id_of(message) == Ok(request_id) {
				# Read on to a message boundary, as roc-playwright's `settle!`.
				while !$pending.is_empty() {
					$pending = message!(read!, $pending)?.rest
				}
				return answer(method, message)
			}
		}
		Err("the Playwright call ${method}: no answer in 100000 messages")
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

## The id of the calls `Missing.request!` sends, whose answers it reads: not
## `call_id`, whose answers nobody reads.
request_id : U64
request_id = 7002

## One message of the driver pipe: a 32-bit little-endian length, then the JSON;
## `rest` is what was read past it.
message! : ({} => Try(List(U8), Str)), List(U8) => Try({ message : List(U8), rest : List(U8) }, Str)
message! = |read!, pending| {
	var $bytes = pending
	while $bytes.len() < 4 {
		$bytes = $bytes.concat(read!({})?)
	}
	head = $bytes
	at = |i| (head.get(i) ?? 0).to_u64()
	length = at(0) + at(1) * 256 + at(2) * 65536 + at(3) * 16777216
	while $bytes.len() < 4 + length {
		$bytes = $bytes.concat(read!({})?)
	}
	Ok({ message: $bytes.take_first(4 + length).drop_first(4), rest: $bytes.drop_first(4 + length) })
}

## The id of a driver message: an answer has one, an event none.
id_of : List(U8) -> Try(U64, [Missing])
id_of = |message| {
	parsed : Try({ id : Try(U64, [Missing]) }, _)
	parsed = Json.parse(Str.from_utf8_lossy(message))
	match parsed {
		Ok(m) => m.id
		Err(_) => Err(Missing)
	}
}

## An answer of the driver: its string, or why not (`request!`).
Answer : {
	result : Try({ value : Try({ s : Str }, [Missing]) }, [Missing]),
	error : Try({ error : { message : Str } }, [Missing]),
}

answer : Str, List(U8) -> Try(Str, Str)
answer = |method, message| {
	call = "the Playwright call ${method} (the protocol of Playwright 1.64, which roc-playwright 0.15.1 speaks)"
	text = Str.from_utf8_lossy(message)
	parsed : Try(Answer, _)
	parsed = Json.parse(text)
	match parsed {
		Ok({ error: Ok(e), .. }) => Err("${call} failed: ${e.error.message}")
		Ok({ result: Ok({ value: Ok(v) }), .. }) => Ok(v.s)
		Ok(_) => Ok("")
		Err(_) => Err("${call} gave an answer that does not parse: ${text}")
	}
}

## A JavaScript string literal.
json : Str -> Str
json = |s| {
	escaped = s.replace_each("\\", "\\\\").replace_each("\"", "\\\"").replace_each("\n", "\\n").replace_each("\r", "\\r").replace_each("\t", "\\t").replace_each("\u(2028)", "\\u2028").replace_each("\u(2029)", "\\u2029")
	"\"${escaped}\""
}
