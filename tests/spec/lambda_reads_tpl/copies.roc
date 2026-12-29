app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../copies/platform/handlers.roc",
}

import core.Ctx
import ReadsActs
import pf.Acts

# The handlers suite of the copy check (tests/copies/run.sh with SUITE=handlers): each turn calls one
# handler of Reads.boink with `n` rows and `n` items in the model. A lambda of a handler that held the
# model would make its write copy a list, and the counts would grow with `n`. ReadsActs is the golden
# tests/boink/lambda_reads/Reads.roc, whose handlers run.sh exposes. `Ctx.none` drops the task: that a
# task which waits does not hold the model is the `expect-law` of tests/spec/specs/lambda_reads.scm.
#
# | Case | The handler |
# | --- | --- |
# | over | a write whose lambda reads another field |
# | next | two writes, the second with a lambda that reads what the first wrote |
# | task | a task that reads a field, between two writes of the field |
# | item | the same with an item of `{#each}` |
chosen : Model, Ctx(Model) => Model
chosen = none

Model : ReadsActs.Model

main : Acts(Model)
main = Acts.{ cases: 1, init, turn! }

init : U64, U64 -> Model
init = |_, n| {
	q: "a",
	limit: 2,
	rows: List.repeat(1, n),
	over: 0,
	list: List.repeat({}, n).map_with_index(|_, i| { id: i, name: "x", seen: "" }),
	log: "",
}

# `q` and the name of item 5 start each turn as small texts, which have no block of their own. A
# text of more than 11 bytes has a block on wasm32, and `item` adds a character in each turn.
turn! : Model, U64, List(U8) => Model
turn! = |{ limit, rows, over, list, log, .. }, _, _| {
	named = list.set(5, { id: 5, name: "x", seen: "" }) ?? []
	chosen({ q: "a", limit, rows, over, list: named, log }, Ctx.none({}))
}

none : Model, Ctx(Model) => Model
none = |m, _| m

over : Model, Ctx(Model) => Model
over = |m, _| ReadsActs.act(0, m, [])

next : Model, Ctx(Model) => Model
next = |m, _| ReadsActs.act(1, m, [])

task : Model, Ctx(Model) => Model
task = |m, ctx| ReadsActs.act_with!(0, m, [], ctx)

item : Model, Ctx(Model) => Model
item = |m, ctx| ReadsActs.act_with!(1, m, [5], ctx)
