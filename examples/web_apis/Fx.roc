import core.Js

## The JS effects of the cases js-* of tests/e2e/web_apis.mjs. Fx.js beside this file implements
## them.
Fx :: [].{
	Counter : [Counter]

	## The input back.
	echo : Js.Call({ text : Str, list : List(U32) }, { text : Str, list : List(U32) }, [Never])
	echo = Js.call("Fx.echo")

	## Fails with its typed error, `Refused` of the input.
	refuse : Js.Call(Str, {}, [Refused(Str)])
	refuse = Js.call("Fx.refuse")

	## Throws an Error with the input as its message.
	explode : Js.Call(Str, {}, [Never])
	explode = Js.call("Fx.explode")

	## Answers a count that is a string, so the answer does not decode.
	wrong : Js.Call({}, { count : U32 }, [Never])
	wrong = Js.call("Fx.wrong")

	## Returns nothing: the answer is `{}`.
	nothing : Js.Call({}, {}, [Never])
	nothing = Js.call("Fx.nothing")

	## Answers `done N` (the call's number) after this many ms; a cancel logs `aborted N`.
	slow : Js.Call(U32, Str, [Never])
	slow = Js.call("Fx.slow")

	## A counter that starts at the input; its free logs `freed COUNT`.
	counter : Js.Call(U32, Js.Handle(Fx.Counter), [Never])
	counter = Js.call("Fx.counter")

	## Adds one to the counter and answers its count.
	bump : Js.Call({ at : { counter : Js.Handle(Fx.Counter) } }, U32, [Never])
	bump = Js.call("Fx.bump")

	## 1, 2, 3 ... every 20 ms, and the end after `count` values (0: no end). Its stop logs
	## `stopped COUNT`.
	ticks : Js.Events({ count : U32 }, U32, [Never])
	ticks = Js.events("Fx.ticks")

	## The name every 20 ms, with no end (the case js-sub). Its stop logs `stopped NAME`.
	named : Js.Events({ name : Str }, Str, [Never])
	named = Js.events("Fx.named")

	## One value, then a failure twice and a value: only the first value and failure arrive.
	broken : Js.Events({}, U32, [Refused(Str)])
	broken = Js.events("Fx.broken")

	## The start throws.
	stillborn : Js.Events({}, U32, [Never])
	stillborn = Js.events("Fx.stillborn")

	## One handle of a counter at 100; its free logs `freed 100`.
	handed : Js.Events({}, Js.Handle(Fx.Counter), [Never])
	handed = Js.events("Fx.handed")

	## The size of a picked file and its first 4 bytes in hex.
	size : Js.Call(U32, { size : U64, head : Str }, [Missing])
	size = Js.call("Fx.size")

	## A new picked file of the input's text: its id.
	make_file : Js.Call(Str, U32, [Never])
	make_file = Js.call("Fx.make_file")
}
