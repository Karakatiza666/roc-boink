import "arena/Arena.rocl" as arena : Str
import rocl.Diff
import rocl.Doc
import rocl.Fmt
import rocl.Lower
import rocl.Report
import rocl.Tree

## `Diff`, `Fmt`, `Tree` and `Report` on a whole level (arena/Arena.rocl), as a person or a model edits it.
ToolTest :: [].{

	## The edits that give an item another owner, by the texts that they replace. The result of `diff`
	## for each is in the tests below.
	edited : List((Str, Str)) -> Str
	edited = |edits| edits.fold(arena, |text, (old, new)| if (text.contains(old)) text.replace_first(old, new) else crash "not in the arena: ${old}")
}

diff : List((Str, Str)) -> Str
diff = |edits| Diff.text(Diff.changes(Doc.read(arena), Doc.read(ToolTest.edited(edits))))

# 1. A wrong indentation: the hunter belongs to the hider.
expect diff([("\thunter = ", "\t\thunter = "), ("\t\t\t.tune", "\t\t\t\t.tune"), ("\t\t\t.at(0, 0.9", "\t\t\t\t.at(0, 0.9")]) == "owner    24 -> 24  hunter: arena -> hider\n"

# 2. An item leaves its loop.
expect diff([("\t\tpillar = fixed(0.4, 1.5, 0.4).at(side, 1.5, side)", "\tpillar = fixed(0.4, 1.5, 0.4).at(4, 1.5, 4)")]) == "owner    22 -> 22  pillar: for side in [-4, 4] -> arena\nchanged  22 -> 22  pillar: side, 1.5, side -> 4, 1.5, 4\n"

# 3. An item with no name leaves its loop.
expect diff([("\t\tfixed(hx, 1.5, hz)", "\tfixed(hx, 1.5, hz)")]) == "owner    16 -> 16  fixed(hx, 1.5, hz).at(x, 1.5, z): for (x, z, hx, hz) in [(0, 12.25, 12.5.. -> arena\n"

# 4. A new item stands one level too deep.
expect diff([("\tdivider = fixed(1.5, 1.45, 0.2).at(0, 1.45, 0)\n", "\tdivider = fixed(1.5, 1.45, 0.2).at(0, 1.45, 0)\n\t\tcrate = prop(Sphere({ r: 1 })).at(3, 1, 3)\n")]) == "added     - -> 19  crate, in divider\n"

# 5. An item at column 0 is a definition, and it takes the items below it.
expect diff([("\tdivider = ", "divider = ")]) == "owner    18 -> 18  divider: arena -> (column 0)\nowner    19 -> 19  fixed(1.2, 0.5, 0.9).at(-6, 0.5, 6): arena -> divider\nowner    20 -> 20  fixed(1.2, 0.5, 0.9).at(6, 0.5, -6): arena -> divider\nowner    21 -> 21  for side in [-4, 4]: arena -> divider\nowner    23 -> 23  hider: arena -> divider\nowner    24 -> 24  hunter: arena -> divider\nowner    27 -> 27  for i in 0.U64..<36: arena -> divider\n"

# 6. The line of a loop is gone, and its item belongs to the wall above.
expect diff([("\tfor side in [-4, 4]\n", "")]) == "owner    22 -> 21  pillar: for side in [-4, 4] -> fixed(1.2, 0.5, 0.9).at(6, 0.5, -6)\nremoved  21 ->  -  for side in [-4, 4]\n"

# 7. An item moves from the `else` to the loop around it.
expect diff([("\t\t\tprop(Capsule", "\t\tprop(Capsule")]) == "owner    38 -> 38  prop(Capsule({ r: 0.6 * s, half: 0.8 *..: else -> for i in 0.U64..<36\n"

# 8. An item with no name moves, and its numbers change too.
expect diff([("\tfixed(1.2, 0.5, 0.9).at(6, 0.5, -6)\n", ""), ("\tdivider = fixed(1.5, 1.45, 0.2).at(0, 1.45, 0)\n", "\tdivider = fixed(1.5, 1.45, 0.2).at(0, 1.45, 0)\n\t\tfixed(1.2, 0.5, 0.9).at(5, 0.5, -7)\n")]) == "owner    20 -> 19  fixed(1.2, 0.5, 0.9).at(5, 0.5, -7): arena -> divider\nchanged  20 -> 19  fixed(1.2, 0.5, 0.9).at(5, 0.5, -7): 6, 0.5, -6 -> 5, 0.5, -7\n"

# 9. The continuation of an item, without its first line, joins the item above.
expect diff([("\thunter = Thing.prop(Capsule({ r: 0.35, half: 0.5 }))\n", "")]) == "changed  23 -> 23  hider: (nothing) -> .tune(|s| { ..s, kind: Character, layer: 2, mask: 7, repor..\nremoved  24 ->  -  hunter\n"

# 10. An item gets a new owner with a name, and moves behind another one.
expect diff([("\tlamp = fixed(0.25, 0.25, 0.25).at(0, 1.45, -4.5)\n", ""), ("\tdivider = fixed", "\troof = Thing.new({}).at(0, 3, 0)\n\t\tlight = fixed(0.25, 0.25, 0.25).at(0, 1.45, -4.5)\n\tdivider = fixed")]) == "owner    17 -> 18  light: arena -> roof\nname     17 -> 18  light: lamp -> light\nadded     - -> 17  roof, in arena\n"

# Edits that keep the owners.
expect diff([("at(8, 0.55, 8)", "at(8, 0.6, 8)"), ("for i in 0.U64..<36", "for i in 0.U64..<40"), ("\tfixed(1.2, 0.5, 0.9).at(-6, 0.5, 6)\n", ""), ("import phys.Phys\n", "import phys.Phys\nimport Props\n")]) == "changed  23 -> 23  hider: 0.55 -> 0.6\nchanged  27 -> 27  for i in 0.U64..<40: 36 -> 40\nadded     - ->  2  import Props\nremoved  19 ->  -  fixed(1.2, 0.5, 0.9).at(-6, 0.5, 6)\n"
expect Diff.changes(Doc.read(arena), Doc.read(arena.replace_each("\t", "   "))) == []

# A formatted file has the same items, and `Fmt.layout` leaves it as it is.
expect match Fmt.layout(Doc.read(arena)) {
	Ok(text) => text == arena and Diff.changes(Doc.read(arena), Doc.read(text)) == []
	Err(_) => False
}

expect {
	rows = Tree.rows(Doc.read(arena))
	pillar = rows.find_first(|r| r.name == "pillar")
	pillar == Ok({ line: 22, owner: 21, depth: 2, kind: "item", name: "pillar", code: "pillar = fixed(0.4, 1.5, 0.4).at(side, 1.5, side)" })
}

small : Str
small = "yard = A.new({})\n\tlamp = B.new(1)\n\tB.new(lamp)\n"

## A report of roc on the made module, in the line that has `code`, `extra` bytes behind the start of `at`.
told : Str, Str, { code : Str, at : Str, extra : U32 }, List(Str) -> Str
told = |mark, title, place, body| {
	lines = Lower.module(Doc.read(small), { module: "Yard", ref: "scene.Ref" }).text.split_on("\n")
	number = lines.find_first_index(|l| l.contains(place.code)) ?? crash "no line has ${place.code}"
	line = lines.get(number) ?? ""
	col = (line.split_on(place.at).first() ?? "").count_utf8_bytes().to_u32_wrap() + 1 + place.extra
	"── ${mark} ${title} ─────── Yard.roc:${(number + 1).to_str()}:${col.to_str()}\n\n${Str.join_with(body, "\n")}\n\n${line.trim()}\n^^^\n\n"
}

## What the author sees of the output of roc.
seen : List(Str) -> Str
seen = |output| {
	doc = Doc.read(small)
	made = Lower.module(doc, { module: "Yard", ref: "scene.Ref" })
	sources = Dict.empty().insert("Yard.roc", { file: "a/Yard.rocl", from: Made({ output: made, names: Doc.sorted_names(doc) }) }).insert("Rules.roc", { file: "a/Rules.roc", from: Roc })
	Report.text(Report.problems(Report.read(Str.join_with(output, "")), sources))
}

expect seen([]) == "" and seen(["No errors found\n", "── 0 errors and 1 warning ─── main.roc\n"]) == ""

# At the word of the author, with no line of the made module.
expect seen([told("✗", "type mismatch", { code: "B.new(1)", at: "1)", extra: 0 }, ["This is a number."])]) == "a/Yard.rocl:2:15: error: type mismatch\n\tThis is a number.\n"

expect seen([told("✗", "undefined variable", { code: "B.new(lamp)", at: "lamp)", extra: 0 }, ["Nothing is named lamp in this scope."])]) == "a/Yard.rocl:3:8: error: undefined variable\n\tNothing is named lamp in this scope.\n\n\t`lamp` is an item of this file. Write `&lamp`.\n"

# A Roc file of the app keeps its lines. A warning in a package is no problem of the app, an error is one.
expect seen(["── ● unused ─── Rules.roc:3:4\n\nx = 1\n^\n\n── ● shadow ─── ../math/Pose.roc:1:2\n\nA type.\n\n── ✗ broken ─── ../math/Pose.roc:5:6\n\nBad.\n"]) == "a/Rules.roc:3:4: warning: unused\n\tx = 1\n\t^\n../math/Pose.roc:5:6: error: broken\n\tBad.\n"

# A crash goes to the line that its message names, and another constant with the same crash is left out.
expect {
	crashed = |message| ["The crash happened in the module Thing (line 215, column 60), with this message:", "", "    ${message}"]
	at = { code: "yard =", at: "yard", extra: 0 }
	# Roc prints no line of the module below the message of a crash.
	bad = "${told("✗", "compile time crash", at, crashed("the thing (line 3): bad")).split_on("\n\nyard =").first() ?? ""}\n\n"
	in_roc = "── ✗ compile time crash ─── Rules.roc:9:1\n\n${Str.join_with(crashed("the thing (line 3): bad"), "\n")}\n\n"
	here = in_roc.replace_each("in the module Thing (line 215, column 60), with", "here:\n\nx = y\n    ^\n\nwith")
	# roc breaks a line that is longer than 80 columns.
	broken = bad.replace_each("(line 215, column 60), with this message:", "(line 215, column 60), with this\nmessage:")
	seen([bad, in_roc, bad]) == "a/Yard.rocl:3:2: error: compile time crash\n\tthe thing (line 3): bad\n" and seen([broken, in_roc]) == seen([bad]) and seen([bad, here]) == seen([bad])
}

# A call that `Lower` wrote: the reason of an unknown type is another error, else it stays.
expect {
	unknown = told("✗", "missing method", { code: ".named(", at: ".named(", extra: 1 }, ["This named call is on a value of type a, which never resolved to a concrete type, so it has no named method."])
	cause = told("✗", "does not exist", { code: "B.new(1)", at: "B.new(1)", extra: 0 }, ["B.new does not exist."])
	seen([unknown, cause]) == "a/Yard.rocl:2:9: error: does not exist\n\tB.new does not exist.\n" and seen([unknown]).starts_with("a/Yard.rocl:2:")
}

expect seen([told("✗", "missing method", { code: ".named(", at: ".named(", extra: 1 }, ["The value's type, which does not have a method named named, is:", "", "    Look"])]).ends_with(": error: missing method\n\tA `Look` cannot have a name.\n")
