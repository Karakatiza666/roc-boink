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
}

## A JavaScript string literal.
json : Str -> Str
json = |s| {
	escaped = s.replace_each("\\", "\\\\").replace_each("\"", "\\\"").replace_each("\n", "\\n").replace_each("\r", "\\r").replace_each("\t", "\\t").replace_each("\u(2028)", "\\u2028").replace_each("\u(2029)", "\\u2029")
	"\"${escaped}\""
}
