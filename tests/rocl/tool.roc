app [main!] { rocl: "../../packages/rocl/main.roc" }

## The reader of `.rocl` files on the command line, for tests/rocl/check.py.
##
## | Command | Output |
## |---|---|
## | `lower NAME REF TEXT` | the Roc module |
## | `errors NAME REF TEXT` | `line:col+len TITLE` and the sentence of each error |
## | `tree TEXT` | `line owner_line kind name` of each item |
## | `bench STEP LINES ROUNDS` | a number that depends on each round. STEP is `read`, `lower` or `change` |
import rocl.Doc
import rocl.Lower

main! = |args|
	match args {
		["lower", name, ref, text] => {
			echo!(lowered(name, ref, text).text)
			Ok({})
		}
		["errors", name, ref, text] => {
			for e in lowered(name, ref, text).errors {
				echo!("${e.line.to_str()}:${e.col.to_str()}+${e.len.to_str()} ${e.title}\n\t${e.text}\n")
			}
			Ok({})
		}
		["tree", text] => {
			items = Doc.items(Doc.read(text))
			for item in items {
				owner =
					match item.owner {
						Owner(o) => (items.get(o) ?? item).line
						Top => 0
					}
				echo!("${item.line.to_str()} ${owner.to_str()} ${Str.inspect(item.piece.kind)} ${item.piece.name}\n")
			}
			Ok({})
		}
		["bench", step, lines, rounds] => {
			echo!("${bench(step, U64.from_str(lines) ?? 0, U64.from_str(rounds) ?? 0).to_str()}\n")
			Ok({})
		}
		_ => Err(Usage)
	}

lowered : Str, Str, Str -> Lower.Output
lowered = |name, ref, text| Lower.module(Doc.read(text), { module: name, ref })

## Each round differs from the others in one number, so that no round can be left out.
bench : Str, U64, U64 -> U64
bench = |step, lines, rounds| {
	text = level(lines)
	doc = Doc.read(text)
	middle = text.count_utf8_bytes() // 2
	var $sum = 0
	var $doc = doc
	var $round = 0
	while $round < rounds {
		mark = "#${$round.to_str()}\n"
		$sum =
			$sum + match step {
				"read" => Doc.items(Doc.read(mark.concat(text))).len()
				"lower" => Lower.module(doc, { module: "Yard${mark}", ref: "scene.Ref" }).text.count_utf8_bytes()
				_ => {
					$doc = Doc.change($doc, { at: middle, remove: 0, insert: "x" })
					Doc.items($doc).len() + Doc.errors($doc).len()
				}
			}
		$round = $round + 1
	}
	$sum
}

## A level with this number of lines: in each group of ten lines a named item with owned items, a
## loop, a reference and an item over three lines.
level : U64 -> Str
level = |lines| {
	var $out = "import scene.Level\n\nyard = Level.new({})\n"
	var $i = 0
	while $i < lines // 10 {
		n = $i.to_str()
		$out = $out.concat("\tbench${n} = Thing.wall(1.2, 0.5, 0.9).at(-6, 0.5, ${n}) # a bench\n\t\tThing.prop(Capsule({ r: 0.1, half: 0.1 })).at(0.4, 0.7, 0).paint(0xFF30_70A0)\n\t\tLook.ball(0.2, 0xFFA0_E0FF)\n\tThing.prop(Box({\n\t\thx: 0.55,\n\t})).at(8, 0.55, 8)\n\tfor i in 0.U64..<4\n\t\tpost${n} = Thing.new({}).at(4 * i.to_f32() - 6, 0, 3)\n\n\tThing.spawn(Kind.Guard({ to: &bench${n} })).at(0, 1, 3)\n")
		$i = $i + 1
	}
	$out
}
