app [Model, main] {
	core: "../../packages/core/main.roc",
	pf: platform "platform/main.roc",
}

import core.Codec
import pf.App

# The memory that `Codec.msgpack` reserves for bad bytes (packages/core/MsgPackLimit.roc):
# SUITE=limit tests/copies/run.sh, with limit_bounds.txt. A turn decodes the same bad bytes, a
# list of 256-byte items whose header declares 262,144 `nil` entries. run.sh builds one program
# for each case, with the case in the line of `chosen`.
#
# | Case | The bytes |
# | --- | --- |
# | first | the bad list alone |
# | second | a good list of the same length, then the bad one |
chosen : [First, Second]
chosen = none

first : [First, Second]
first = First

second : [First, Second]
second = Second

Row : (U64, U64, U64, U64, U64, U64, U64, U64)

# 256 bytes in memory.
Big : { a : Row, b : Row, c : Row, d : Row }

Model : { bytes : List(U8), refused : U64 }

main : App(Model)
main = App.{ cases: 1, init, turn }

# A list header for 262,144 entries, then each of them the byte `entry`.
long : U8 -> List(U8)
long = |entry| [0xdd, 0, 4, 0, 0].concat(List.repeat(entry, 262144))

init : U64, U64 -> Model
init = |_, _| {
	bytes = match chosen {
		First => long(0xc0)
		# A map of two fields: `a`, a list of 262,144 numbers, then `b`, the bad list.
		Second => [0x82, 0xa1, 'a'].concat(long(7)).concat([0xa1, 'b']).concat(long(0xc0))
	}
	{ bytes, refused: 0 }
}

alone : Codec(List(Big))
alone = Codec.msgpack({})

after : Codec({ a : List(U8), b : List(Big) })
after = Codec.msgpack({})

turn : Model, U64, List(U8) -> Model
turn = |m, _, _| {
	refused = match chosen {
		First => alone.decode(m.bytes).is_err()
		Second => after.decode(m.bytes).is_err()
	}
	if (refused) { ..m, refused: m.refused + 1 } else { ..m, bytes: [] }
}
