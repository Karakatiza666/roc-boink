import core.Frame
import input.Actions
import input.Bindings
import input.Mapper

## The input of a frame as actions.
RoccoInput :: [].{

	## The actions of a turn. An arrival turn has the levels of the last frame, and no press.
	actions : Mapper(a), Bindings(a), Frame.Input -> { mapper : Mapper(a), first : Actions(a), later : Actions(a) }
	actions = |mapper, keys, i|
		match i.turn {
			Vsync => mapper.eval(keys, i.controls, i.gap_ns)
			Arrival(_) => {
				kept = mapper.kept()
				{ mapper, first: kept, later: kept }
			}
		}
}
