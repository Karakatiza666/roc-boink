## A plugin that fails on purpose, by the first word of the file: `crash` crashes,
## `spin` never ends (boink stops it at its time limit), `memory` asks for 4 GiB (the
## runner's memory limit), `deep N` recurses N calls deep, not as a tail call (the stack).
## Any other file is copied as it is. It claims `.bad` files.
import plugin.BoinkPlugin exposing [Config, Diag, Env, Input, Output, Plugin]

Bad :: [].{
	plugin : Plugin({}, {})
	plugin = {
		name: "bad",
		version: "0.1.0",
		configure: |{}, _env| Ok(({ claims: [".bad"], virtual: [] }, {})),
		transform: transform,
	}
}

## Counts up from `n` and never returns: each step needs the one before it.
spin : U64 -> U64
spin = |n| if (n == 0) 0 else spin(n.plus_wrap(1).max(1))

## `n` calls on the stack: each step needs the result of the one below it.
depth : U64 -> U64
depth = |n| if (n == 0) 1 else (depth(n - 1) * 31 + n) % 1000003

transform : {}, Input -> Try(Output, List(Diag))
transform = |{}, input|
	if input.text.starts_with("crash") {
		crash "the bad plugin crashes on purpose"
	} else if input.text.starts_with("spin") {
		Ok({ kind: Boink, text: spin(input.text.count_utf8_bytes()).to_str(), runs: [], anchors: [], deps: [] })
	} else if input.text.starts_with("memory") {
		big = List.repeat(0.U8, 4_000_000_000)
		Ok({ kind: Boink, text: big.len().to_str(), runs: [], anchors: [], deps: [] })
	} else if input.text.starts_with("deep ") {
		n = U64.from_str(input.text.drop_prefix("deep ").trim()) ?? 0
		Ok({ kind: Boink, text: "<p>${depth(n).to_str()}</p>", runs: [], anchors: [], deps: [] })
	} else {
		Ok({ kind: Boink, text: input.text, runs: [], anchors: [], deps: [] })
	}
