import areas.Areas

## The kinds of ground of Field.rocl.
Land := [Meadow, Road, Wood, Water].{
	is_eq : _
	encoder_for : _
	parser_for : _

	look : Land -> Areas.Look
	look = |land|
		match land {
			Meadow => Areas.look(0xFF36_9C56)
			Road => Areas.look(0xFF70_9CB4)
			Wood => Areas.look(0xFF18_3020)
			Water => { ..Areas.look(0xFFC0_6430), hold: 0 }
		}

	## The percent of the full speed on foot.
	pace : Land -> U32
	pace = |land|
		match land {
			Meadow => 100
			Road => 125
			Wood => 60
			Water => 0
		}

	## The level of the water of the pond.
	level : F32
	level = -0.5

	## The row in the tables of `Walk`.
	index : Land -> U32
	index = |land|
		match land {
			Meadow => 0
			Road => 1
			Wood => 2
			Water => 3
		}

	all : List(Land)
	all = [Meadow, Road, Wood, Water]
}
