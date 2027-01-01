import draw.Draw
import draw.Models
import stage.Mood

## The GPU objects of the models and of the book, as a `Show` holds them (`Show.Art`), and in `boink dev` the changed
## numbers of the text files. They are in a box, which a turn passes on, so that a turn does not copy them into the
## new model. `chosen` is outside of it, because a change of the box takes 600 bytes more of code.
ShowArt :: { held : Box({ models : Models.Handles, sprites : Draw.Handles, now : Mood.Now }), chosen : U64 }.{

	make : Models.Handles, Draw.Handles -> ShowArt
	make = |of_models, of_sprites| { held: Box.box({ models: of_models, sprites: of_sprites, now: Built }), chosen: 0 }

	## For `Streams` and `Models.draw` in the functions that `Show.parts` serves.
	models : ShowArt -> Models.Handles
	models = |art| Box.unbox(art.held).models

	## For `Draw` in the same functions.
	sprites : ShowArt -> Draw.Handles
	sprites = |art| Box.unbox(art.held).sprites

	now : ShowArt -> Mood.Now
	now = |art| Box.unbox(art.held).now

	## 0, or 1 more than the row of the quality of `Kit.drawn` and `Kit.redraw!`.
	quality : ShowArt -> U64
	quality = |art| art.chosen

	with_quality : ShowArt, U64 -> ShowArt
	with_quality = |art, chosen| { ..art, chosen }

	with_models : ShowArt, Models.Handles -> ShowArt
	with_models = |{ held, chosen }, made| { held: Box.box({ ..Box.unbox(held), models: made }), chosen }

	with_sprites : ShowArt, Draw.Handles -> ShowArt
	with_sprites = |{ held, chosen }, made| { held: Box.box({ ..Box.unbox(held), sprites: made }), chosen }

	with_rows : ShowArt, Mood.Rows -> ShowArt
	with_rows = |{ held, chosen }, rows| { held: Box.box({ ..Box.unbox(held), now: Changed(rows) }), chosen }
}
