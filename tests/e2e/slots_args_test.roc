# Slot arguments (JF7 C4, examples/slots_args), on the check host. Items renders its
# slot `row` in its each and gives it the item; the app's row content reads the item and
# runs an each over `item.tags`. Two renders its slot `cell` at each depths 0 and 2. Fw
# forwards the app's children into its row content, which Items renders in its each. The
# Case renders its slots `head` and `row` in a `{:case}`, `row` in an each there. The
# Lab gives its slot a prop. A hole that reads a slot argument reads the state path of its
# use and what the props of the use read (C4c): the counts show that a write of another
# path does not call it. `cap` writes the items from the component, in the app and in Fw.
# An each over `marks` (a list of the app) in the content of Items and of Lab has items that
# read the argument: the each watches what the use reads.
# The index of an each over a list in a slot argument (C6, F2) has its own path, which no
# write overlaps (Items: `.ti` in the app, `.fi` in Fw, a component parent; Ix: `.xi`, `.xm`).
# Only the index pass of an item that moved calls an index hole, and that pass calls no
# hole that reads the argument alone: each hole gets at most one call for a write. A use
# without state and props (Fix: `.fx`) has a constant argument. No write of `n`, and no
# write that keeps the index of an item (`tag`, `ren`, `cap`), calls an index hole; `rev`,
# `rot` and `cut` shift the items from the component, and the index holes of the items
# that moved show the new index (`rev`: 2 of 4 in Items, 2 of 2 in Fw; `rot`: 2 of 3 in
# each each of Ix). `cut` is a `|shape` write: only the index mark of the each refreshes
# the items of the each whose items read only the index (`.xm`). `bump` writes `c`,
# another path of Fw: it does not call the index holes of Fw.
# `swap` is a handler of the app that writes `fw.l` (the field its record update changes, so
# the holes of `fw.c` are not called: 11 calls, was 13 when it wrote `fw`), and shifts the
# tags. The index path in Fw is stated from the root, so the write does not overlap it: only
# the index pass calls the index holes of Fw.
# A second each of Fw over the same list shows its items (C7, `.ft`): in a component parent
# the item accessor takes the content frame and no scope. `rev` in Fw shifts them; `bump` and
# a write of `n` do not call their holes.
# render law and the read-set promise hold after every step.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("slots_args", ".inc")?
	expect_eq!(page, all_text(".row"), "amax00y01up,bmbz00up,p01gh00,q00", Mount)?
	expect_eq!(page, all_text(".x"), "H:0,c1:0,c2:0,c3:0", MountTwo)?
	expect_eq!(page, all_text(".ch, .cv"), "o:0,ko0,lo0", MountCase)?
	expect_eq!(page, all_text(".ti, .fi, .xi, .xp, .fx"), "0,1,0,0,1,0r,1s,2t,0,0u,1v", MountIndex)?
	expect_eq!(page, all_text(".ft"), "g,h", MountShown)?
	law!(page, LawMount)?
	page.find(".inc").click!()?
	expect_eq!(page, counts, "21|6", Inc)?
	law!(page, Inc)?
	expect_eq!(page, all_text(".out, .t, .x, .f, .lq, .lm"), "1,x10,y11,z10,H:1,c1:1,c2:1,c3:1,1,1,1,m1", IncText)?
	page.find(".up >> nth=1").click!()?
	expect_eq!(page, counts, "21|6", Up)?
	law!(page, Up)?
	page.find(".tag").click!()?
	expect_eq!(page, counts, "13|6", Tag)?
	law!(page, Tag)?
	expect_eq!(page, all_text(".row"), "amax110y111w112up,bmbz110up,p01gh011,q011", TagText)?
	page.find(".ren").click!()?
	expect_eq!(page, counts, "11|6", Ren)?
	law!(page, Ren)?
	expect_eq!(page, all_text(".nm, .mk"), "a,ma,B,mB", RenText)?
	page.find(".cap >> nth=0").click!()?
	expect_eq!(page, counts, "11|6", Cap)?
	law!(page, Cap)?
	expect_eq!(page, all_text(".nm, .mk, .fw"), "a!,ma!,B!,mB!,p,q", CapText)?
	page.find(".cap >> nth=1").click!()?
	expect_eq!(page, counts, "9|6", CapFw)?
	law!(page, CapFw)?
	expect_eq!(page, all_text(".nm, .fw"), "a!,B!,p!,q!", CapFwText)?
	page.find(".rev >> nth=0").click!()?
	expect_eq!(page, counts, "13|6", Rev)?
	law!(page, Rev)?
	expect_eq!(page, all_text(".t"), "w110,y111,x112,z110", RevText)?
	page.find(".rev >> nth=1").click!()?
	expect_eq!(page, counts, "11|6", RevFw)?
	law!(page, RevFw)?
	expect_eq!(page, all_text(".ti, .fi"), "0,1,2,0,0,1", RevFwText)?
	expect_eq!(page, all_text(".ft"), "h,g", RevFwShown)?
	page.find(".rot").click!()?
	expect_eq!(page, counts, "10|6", Rot)?
	law!(page, Rot)?
	expect_eq!(page, all_text(".xi, .xm, .xp, .fx"), "0t,1s,2r,0,1,2,11,0u,1v", RotText)?
	page.find(".bump >> nth=0").click!()?
	expect_eq!(page, counts, "7|6", Bump)?
	law!(page, Bump)?
	expect_eq!(page, all_text(".fi, .bump"), "0,1,1,1", BumpText)?
	page.find(".swap").click!()?
	expect_eq!(page, counts, "11|6", Swap)?
	law!(page, Swap)?
	expect_eq!(page, all_text(".fi, .ft"), "0,1,g,h", SwapText)?
	page.find(".cut").click!()?
	expect_eq!(page, counts, "9|4", Cut)?
	law!(page, Cut)?
	expect_eq!(page, all_text(".xi, .xm"), "0s,1r,0,1", CutText)?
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
