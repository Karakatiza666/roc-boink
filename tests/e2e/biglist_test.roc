# List culling on the web (examples/biglist, `Html.each_window`, docs/gpu/blitz-design.md
# 8.4): 100,000 rows of 24 px, only the window and an overscan mounted between spacers. A
# scroll moves the window and keeps the nodes of the rows that stay; the focused row stays
# mounted (its node, focus and text) while scrolled out; rows keep the CSS `:nth-child`
# stripe and Tailwind's `odd:`/`even:` of their index in the whole list after scrolls by
# odd numbers of rows; the render law holds after every update.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import Browser

rows_js = "document.querySelectorAll('#list > .row').length"
bg_js = |id| "getComputedStyle(document.getElementById('${id}')).backgroundColor"
white = "rgb(255, 255, 255)"
blue = "rgb(220, 232, 255)"
amber = "oklch(0.962 0.059 95.617)"
sky = "oklch(0.951 0.026 236.824)"

# Scroll a box to `top` px, then wait for the row `id` to be mounted.
scroll_to! = |page, box, top, id| {
	_ = Browser.eval!(page, "document.getElementById('${box}').scrollTop = ${top.to_str()}")?
	wait_eq!(page, "!!document.getElementById('${id}')", "true", ScrollTo(box, top), 50)
}

main! = |_args| {
	{ browser, page } = Browser.open!("biglist", "#r0")?
	expect_eq!(page, rows_js, "15", Mounted)?
	expect_eq!(page, "document.querySelectorAll('#list > .boink-spacer').length", "3", Spacers)?
	expect_eq!(page, "document.getElementById('list').scrollHeight", "2400000", ScrollHeight)?
	expect_eq!(page, "document.querySelector('#list > .row:nth-child(3)').id", "r0", Third)?
	expect_eq!(page, bg_js("r0"), white, Zebra0)?
	expect_eq!(page, bg_js("r1"), blue, Zebra1)?

	# 5 rows down (the window starts at row 1), then 1, then 3: odd numbers of rows.
	_ = Browser.eval!(page, "window.n7 = document.getElementById('r7')")?
	scroll_to!(page, "list", 120, "r19")?
	expect_eq!(page, "document.getElementById('r0') === null", "true", R0Gone)?
	expect_eq!(page, "[1, 2, 5].map((i) => getComputedStyle(document.getElementById('r' + i)).backgroundColor).join(' | ')", "${blue} | ${white} | ${blue}", Zebra5)?
	scroll_to!(page, "list", 144, "r20")?
	expect_eq!(page, "document.getElementById('r1') === null", "true", R1Gone)?
	expect_eq!(page, "[2, 3, 6].map((i) => getComputedStyle(document.getElementById('r' + i)).backgroundColor).join(' | ')", "${white} | ${blue} | ${white}", Zebra6)?
	scroll_to!(page, "list", 216, "r23")?
	expect_eq!(page, "[5, 9, 10].map((i) => getComputedStyle(document.getElementById('r' + i)).backgroundColor).join(' | ')", "${blue} | ${blue} | ${white}", Zebra9)?
	# Kept rows keep their nodes.
	expect_eq!(page, "document.getElementById('r7') === window.n7", "true", KeptNode)?

	# Tailwind `odd:`/`even:` on the second list after scrolls by 5, 1 and 3 rows.
	expect_eq!(page, "[0, 1].map((i) => getComputedStyle(document.getElementById('t' + i)).backgroundColor).join(' | ')", "${amber} | ${sky}", Tw0)?
	scroll_to!(page, "tw", 120, "t12")?
	scroll_to!(page, "tw", 144, "t15")?
	expect_eq!(page, "document.getElementById('t1') === null", "true", T1Gone)?
	expect_eq!(page, "[2, 7].map((i) => getComputedStyle(document.getElementById('t' + i)).backgroundColor).join(' | ')", "${amber} | ${sky}", Tw6)?
	scroll_to!(page, "tw", 216, "t18")?
	expect_eq!(page, "[9, 10].map((i) => getComputedStyle(document.getElementById('t' + i)).backgroundColor).join(' | ')", "${sky} | ${amber}", Tw9)?

	# The focused row stays mounted while scrolled out, above and below the window.
	scroll_to!(page, "list", 0, "r0")?
	page.find("#r6 .note").fill!("hello")?
	_ = Browser.eval!(page, "window.n6 = document.querySelector('#r6 .note')")?
	expect_eq!(page, "document.getElementById('status').textContent", "100000 rows; 0 done; focus 6", Pinned)?
	scroll_to!(page, "list", 2400, "r100")?
	expect_eq!(page, "document.querySelector('#r6 .note') === window.n6 && document.activeElement === window.n6", "true", PinnedAbove)?
	expect_eq!(page, "Math.round(document.getElementById('r6').getBoundingClientRect().top - document.getElementById('list').getBoundingClientRect().top + 2400)", "145", PinnedAt)?
	expect_eq!(page, bg_js("r6"), white, PinnedStripe)?
	scroll_to!(page, "list", 100, "r5")?
	expect_eq!(page, "document.querySelector('#r6 .note') === window.n6 && document.activeElement === window.n6 && window.n6.value", "hello", Back)?
	scroll_to!(page, "list", 2400, "r100")?
	page.find("#r101 .note").fill!("far")?
	_ = Browser.eval!(page, "window.n101 = document.querySelector('#r101 .note')")?
	scroll_to!(page, "list", 0, "r0")?
	expect_eq!(page, "document.querySelector('#r101 .note') === window.n101 && document.activeElement === window.n101", "true", PinnedBelow)?
	expect_eq!(page, bg_js("r101"), blue, PinnedBelowStripe)?
	expect_eq!(page, "document.getElementById('r6') !== null && document.querySelector('#r6 .note') !== window.n6 && document.querySelector('#r6 .note').value", "hello", Remounted)?

	# A checkbox writes its own row (the index in the list).
	scroll_to!(page, "list", 2400, "r103")?
	page.find("#r103 .done").click!()?
	expect_eq!(page, "document.getElementById('status').textContent", "100000 rows; 1 done; focus 103", Toggled)?
	scroll_to!(page, "list", 0, "r0")?
	scroll_to!(page, "list", 2400, "r103")?
	expect_eq!(page, "document.querySelector('#r103 .done').checked", "true", Kept)?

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
