# Plays a tape of tests/spec/tape.roc in a native program: the step of the web app, on another
# target. Each command list must have the hash that the tape holds, and the tape must hold the
# number of turns given.
#
#   roc tests/spec/tape_replay.roc -- FILE.tape TURNS
#
# Exit 0: all turns are equal. Exit 1: a damaged tape, or a turn that differs. Run from the repo
# root.
app [main!] {
	core: "../../packages/core/main.roc",
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
}

import TapeStep
import core.Frame
import core.Tape
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout

main! = |raw_args| {
	args = raw_args.map(|a| OsStr.to_str_try(a) ?? "")
	(file, want) = match args {
		[.., f, n] => (f, U64.from_str(n) ?? 0)
		_ => return fail!("usage: tape_replay FILE.tape TURNS")
	}
	bytes = match Path.read_bytes!(Path.unix(file)) {
		Ok(b) => b
		Err(_) => return fail!("${file}: cannot read it")
	}
	match Tape.from_bytes(bytes) {
		Err(BadTape) => fail!("${file}: not a tape")
		Err(OtherContract(n)) => fail!("${file}: tape contract ${n.to_str()}")
		Ok(tape) => {
			start = { world: TapeStep.init, turns: 0.U64, bad: Err(None) }
			match Tape.fold(tape, start, turn) {
				Err(CutTurn(n)) => fail!("${file}: turn ${n.to_str()} is cut")
				Err(BadRecord(n)) => fail!("${file}: a damaged record after turn ${n.to_str()}")
				Ok(ran) =>
					match ran.bad {
						Ok(at) => fail!("turn ${at.to_str()}: the command list differs")
						Err(None) =>
							if ran.turns == want {
								Stdout.line!("tape: ${ran.turns.to_str()} turns equal") ?? {}
								Ok({})
							} else {
								fail!("${file}: ${ran.turns.to_str()} turns, not ${want.to_str()}")
							}
					}
			}
		}
	}
}

Run : { world : TapeStep.World, turns : U64, bad : Try(U64, [None]) }

turn : Run, Frame.Raw, U32 -> Run
turn = |r, raw, hash| {
	world = TapeStep.step(r.world, Frame.decode(raw))
	same = fnv(TapeStep.out(world).commands) == hash
	bad = if (same or r.bad.is_ok()) r.bad else Ok(r.turns)
	{ world, turns: r.turns + 1, bad }
}

# FNV-1a with 32 bits, as core `Tape`.
fnv : List(U8) -> U32
fnv = |bytes| bytes.fold(0x811C9DC5, |h, b| h.bitwise_xor(b.to_u32()).times_wrap(16777619))

fail! = |why| {
	Stderr.line!("tape: ${why}") ?? {}
	Err(Exit(1))
}
