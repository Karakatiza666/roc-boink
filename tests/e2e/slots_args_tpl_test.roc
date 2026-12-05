# Slot arguments (JF7 C4, examples/slots_args_tpl), on the check host. Items renders its
# slot `row` in its each and gives it the item; the app's row content reads the item and
# runs an each over `item.tags`. Two renders its slot `cell` at each depths 0 and 2. Fw
# forwards the app's children into its row content, which Items renders in its each. The
# Case renders its slots `head` and `row` in a `{:case}`, `row` in an each there. The
# Lab gives its slot a prop. A hole that reads a slot argument reads the state path of its
# use and what the props of the use read (C4c): the counts show that a write of another
# path does not call it. `cap` writes the items from the component, in the app and in Fw.
# An each over `marks` (a list of the app) in the content of Items and of Lab has items that
# read the argument: the each watches what the use reads.
# render law and the read-set promise hold after every step.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("slots_args_tpl", ".inc")?
	expect_eq!(page, all_text(".row"), "amax0y0up,bmbz0up,p0,q0", Mount)?
	expect_eq!(page, all_text(".x"), "H:0,c1:0,c2:0,c3:0", MountTwo)?
	expect_eq!(page, all_text(".ch, .cv"), "o:0,ko0,lo0", MountCase)?
	law!(page, LawMount)?
	page.find(".inc").click!()?
	expect_eq!(page, counts, "15|0", Inc)?
	law!(page, Inc)?
	expect_eq!(page, all_text(".out, .t, .x, .f, .lq, .lm"), "1,x1,y1,z1,H:1,c1:1,c2:1,c3:1,1,1,1,m1", IncText)?
	page.find(".up >> nth=1").click!()?
	expect_eq!(page, counts, "15|0", Up)?
	law!(page, Up)?
	page.find(".tag").click!()?
	expect_eq!(page, counts, "12|6", Tag)?
	law!(page, Tag)?
	expect_eq!(page, all_text(".row"), "amax11y11w11up,bmbz11up,p11,q11", TagText)?
	page.find(".ren").click!()?
	expect_eq!(page, counts, "11|6", Ren)?
	law!(page, Ren)?
	expect_eq!(page, all_text(".nm, .mk"), "a,ma,B,mB", RenText)?
	page.find(".cap >> nth=0").click!()?
	expect_eq!(page, counts, "11|6", Cap)?
	law!(page, Cap)?
	expect_eq!(page, all_text(".nm, .mk, .fw"), "a!,ma!,B!,mB!,p,q", CapText)?
	page.find(".cap >> nth=1").click!()?
	expect_eq!(page, counts, "3|2", CapFw)?
	law!(page, CapFw)?
	expect_eq!(page, all_text(".nm, .fw"), "a!,B!,p!,q!", CapFwText)?
	page.find(".flip").click!()?
	law!(page, Shut)?
	expect_eq!(page, all_text(".shut, .ch, .cv"), "shut", ShutText)?
	page.find(".flip").click!()?
	law!(page, Open)?
	expect_eq!(page, all_text(".shut, .ch, .cv"), "o:11,ko11,lo11", OpenText)?
	browser.close!()?
	Ok({})
}

all_text = |sel| "Array.from(document.querySelectorAll('${sel}')).map((e) => e.textContent).join(',')"

# The hole calls and the key reads of the last update.
counts = "app.stats.calls + '|' + app.stats.keys"

law! = |page, label| {
	got = Browser.law!(page)?
	if got.starts_with("ok ") Ok({}) else Err(RenderLaw(label, got))
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}
