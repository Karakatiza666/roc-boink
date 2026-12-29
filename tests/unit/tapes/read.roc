# The reader of core `Tape` on the shared tapes of this folder (make.py has the format): the turns of
# each whole tape, and the number of turns before the end of a cut or damaged one. Core does not
# look for a call that is answered twice.
#
#   roc tests/unit/tapes/read.roc -- tests/unit/tapes/*.tape      from the repo root. Exit 1: one differs.
app [main!] {
	core: "../../../packages/core/main.roc",
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
}

import core.Frame
import core.Tape
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout

main! = |raw_args| {
	files = raw_args.map(|a| OsStr.to_str_try(a) ?? "").keep_if(|a| a.ends_with(".tape") and !a.ends_with("answered-twice.tape"))
	var $bad = files.is_empty()
	for file in files {
		bytes = Path.read_bytes!(Path.unix(file)) ?? []
		want = expected(Str.from_utf8_lossy(Path.read_bytes!(Path.unix("${file.drop_suffix(".tape")}.txt")) ?? []))
		got = listing(bytes)
		if got != want {
			$bad = True
			Stderr.line!("${file}:\n${Str.join_with(got, "\n")}\nnot\n${Str.join_with(want, "\n")}") ?? {}
		}
	}
	if $bad {
		Err(Exit(1))
	} else {
		Stdout.line!("tapes: core Tape reads ${files.len().to_str()}") ?? {}
		Ok({})
	}
}

expected : Str -> List(Str)
expected = |text| {
	lines = text.split_on("\n").keep_if(|l| l != "")
	# A game sees the kind of a turn only in its word 13.
	turns = lines.keep_if(|l| l.starts_with("turn ")).map(|l| l.replace_first(" vsync ", " ").replace_first(" arrival ", " "))
	match lines.last() ?? "" {
		"whole" | "open" => turns
		"cut" => ["cut after ${turns.len().to_str()}"]
		"damaged" => ["damaged after ${turns.len().to_str()}"]
		other => [other]
	}
}

listing : List(U8) -> List(Str)
listing = |bytes|
	match Tape.from_bytes(bytes) {
		Err(BadTape) => ["not a tape"]
		Err(OtherContract(n)) => ["contract ${n.to_str()}"]
		Ok(tape) =>
			match tape.fold([], |l, raw, hash| l.append(turn(l.len(), raw, hash))) {
				Ok(l) => l
				Err(CutTurn(n)) => ["cut after ${n.to_str()}"]
				Err(BadRecord(n)) => ["damaged after ${n.to_str()}"]
			}
	}

turn : U64, Frame.Raw, U32 -> Str
turn = |n, raw, hash| {
	word = |i| U32.from_le_bytes(raw.fixed, 4 * i) ?? 0
	words = (0.U64..<200).iter().keep_if(|i| word(i) != 0).map(|i| " ${i.to_str()}=${hex(word(i), 1)}").collect()
	lists = [raw.events, raw.readbacks, raw.mail].map(|l| if (l.is_empty()) " -" else " ${Str.join_with(l.map(|b| hex(b.to_u32(), 2)), "")}")
	"turn ${n.to_str()} ${(raw.fixed.len() // 4).to_str()} ${hex(hash, 8)}${Str.join_with(words, "")} |${Str.join_with(lists, "")}"
}

# At least `width` digits.
hex : U32, U64 -> Str
hex = |n, width| {
	digit = "0123456789abcdef".to_utf8().get((n % 16).to_u64()) ?? '0'
	rest = if (n > 15 or width > 1) hex(n // 16, if (width > 0) width - 1 else 0) else ""
	"${rest}${Str.from_utf8_lossy([digit])}"
}
