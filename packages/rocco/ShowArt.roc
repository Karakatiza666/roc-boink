import draw.Draw
import draw.Models

## The GPU objects of the models and of the book, as a `Show` holds them (`Show.Art`). They are
## in a box, which a turn passes on, so that a turn does not copy them into the new model.
ShowArt :: { held : Box({ models : Models.Handles, sprites : Draw.Handles }) }.{

	make : Models.Handles, Draw.Handles -> ShowArt
	make = |of_models, of_sprites| { held: Box.box({ models: of_models, sprites: of_sprites }) }

	## For `Streams` and `Models.draw` in the functions that `Show.parts` serves.
	models : ShowArt -> Models.Handles
	models = |art| Box.unbox(art.held).models

	## For `Draw` in the same functions.
	sprites : ShowArt -> Draw.Handles
	sprites = |art| Box.unbox(art.held).sprites
}
