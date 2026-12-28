import anim.Anim
import assets.Library
import assets.Look
import draw.Draw
import draw.Models
import draw.Pen
import input.Mapper
import rb.Store
import sound.Sound
import sound.Speakers
import stage.Stage
import stream.Cells
import text.Book
import ShowArt

## What a frame shows and what it sounds like. `Kit` gives a `Show` to the function `show` of the
## game, which passes it through these methods. `eye` comes first.
##
## Each method is one call of an engine package. The functions `stage`, `models_with` and
## `speakers` reach the packages for the rest of what they can do. Pass them the values that the
## function needs as `c`: a function that captures nothing makes no allocation.
Show :: { stage : Stage, models : Models, speakers : Speakers, library : Library, art : Show.Art, cells : Cells, alpha : F32, size : Stage.Size, device : Mapper.Device, groups : U64 }.{

	## The GPU objects of the models and of the book. `art.models()` and `art.sprites()` read them.
	Art : ShowArt

	Parts : { stage : Stage, models : Models, speakers : Speakers, library : Library, art : Show.Art, cells : Cells, alpha : F32, size : Stage.Size, device : Mapper.Device, groups : U64 }

	## Where the frame is between the last two steps, 0 to 1.
	alpha : Show -> F32
	alpha = |s| s.alpha

	## The size of the canvas.
	size : Show -> Stage.Size
	size = |s| s.size

	## The device that the player used last, for `show_as`: the image of a button that a text names.
	device : Show -> Mapper.Device
	device = |s| s.device

	## Whether the debug panel shows the group at this place in `groups` of its `Debug.Spec`. False
	## while the panel is closed, and in a game with no `debug`.
	debugs : Show, U64 -> Bool
	debugs = |s, group| s.groups.shr_wrap(group.to_u8_wrap()).bitwise_and(1) == 1

	## The camera of the picture, and the ear. In `Deep` the ear is at the camera. In the plane it
	## is above the middle of the picture, which is 40 units wide for `near` and `far` of a sound
	## (`Speakers.hear_picture`).
	eye : Show, Stage.Eye -> Show
	eye = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }, at| {
		a2 = a.begin(at, f)
		b2 = b.begin(library, a2.eye_of())
		d2 = match at {
			Deep(camera) => d.hear3(camera)
			Plane({ x, y, zoom }) => d.hear_picture({ x, y, width: f.width.to_f32() / f.scale.max(0.01) / zoom.max(0.000001) })
			Field({ width, height }) => d.hear_picture({ x: width / 2, y: height / 2, width })
		}
		{ stage: a2, models: b2, speakers: d2, library, art, cells, alpha: e, size: f, device: h, groups: i }
	}

	light : Show, Stage.Light -> Show
	light = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }, l| { stage: a.light(l), models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }

	## The models of a store, between the last two steps.
	models : Show, Store(e) -> Show where [e.pose3 : e -> Store.Pose3, e.look : e -> Look]
	models = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }, all| { stage: a, models: b.batch(all, e), speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }

	## The animated models of a store.
	actors : Show, Store(e) -> Show where [e.pose3 : e -> Store.Pose3, e.look : e -> Look, e.anim : e -> Anim]
	actors = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }, all| { stage: a, models: b.actors(all, e), speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }

	## One model that is in no store.
	model : Show, Look, Store.Pose3 -> Show
	model = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }, look, at| { stage: a, models: b.one(look, at), speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }

	## The sprites of a store. `depth` orders the stores: a store with a larger one lies behind.
	sprites : Show, F32, Store(e) -> Show where [e.pose : e -> Store.Pose, e.draw : e, Pen, Store.Pose -> Pen]
	sprites = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }, depth, all| { stage: Draw.batch(a, art.sprites(), Blend(depth), all, e), models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }

	## The sprites and texts of a store in 3D, such as names above heads. They face the camera.
	sprites3 : Show, F32, Store(e) -> Show where [e.pose3 : e -> Store.Pose3, e.draw3 : e, Pen, Store.Pose3 -> Pen]
	sprites3 = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }, depth, all| { stage: Draw.batch3(a, art.sprites(), Blend(depth), all, e), models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }

	## Texts, numbers and images on the screen, in CSS pixels from the top left corner. `c` has the
	## values that `f` shows.
	hud : Show, c, (Pen, c -> Pen) -> Show
	hud = |s, c, f| s.paint(Screen, c, f)

	## `hud` for any phase of the picture, such as `Over` for marks in the world.
	paint : Show, Stage.Phase, c, (Pen, c -> Pen) -> Show
	paint = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }, phase, c, go| { stage: Draw.paint(a, art.sprites(), phase, c, go), models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }

	## Show the picture of the second image in the place of the first, such as another button.
	show_as : Show, Book.Image, Book.Image -> Show
	show_as = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }, first, second| { stage: Draw.show_as(a, art.sprites(), first, second), models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }

	## What the entities of a store sound like in this frame. `tag`, below 63, tells stores apart.
	voices : Show, U64, Store(e) -> Show where [e.pose : e -> Store.Pose, e.voice : e -> Speakers.Voice]
	voices = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }, tag, all| { stage: a, models: b, speakers: d.batch(library, tag, all, e), library, art, cells, alpha: e, size: f, device: h, groups: i }

	voices3 : Show, U64, Store(e) -> Show where [e.pose3 : e -> Store.Pose3, e.voice : e -> Speakers.Voice]
	voices3 = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }, tag, all| { stage: a, models: b, speakers: d.batch3(library, tag, all, e), library, art, cells, alpha: e, size: f, device: h, groups: i }

	## The music. Another track fades over one second.
	music : Show, Sound -> Show
	music = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }, song| { stage: a, models: b, speakers: d.music(library, 0, Track(song, { fade_ns: 1000000000, start: Now })), library, art, cells, alpha: e, size: f, device: h, groups: i }

	## Any call of `Stage`, `Draw`, `Particles` or another package that draws. `f` gets `alpha`.
	stage : Show, c, (Stage, c, F32 -> Stage) -> Show
	stage = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }, c, go| { stage: go(a, c, e), models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }

	models_with : Show, c, (Models, c, F32 -> Models) -> Show
	models_with = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }, c, go| { stage: a, models: go(b, c, e), speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }

	speakers : Show, c, (Speakers, Library, c, F32 -> Speakers) -> Show
	speakers = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }, c, go| { stage: a, models: b, speakers: go(d, library, c, e), library, art, cells, alpha: e, size: f, device: h, groups: i }

	## The cells of a streamed world, for `stage`: `s.stage_cells(c, |stage, cells, c, alpha| ..)`.
	stage_cells : Show, c, (Stage, Cells, c, F32 -> Stage) -> Show
	stage_cells = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }, c, go| { stage: go(a, cells, c, e), models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }

	## For a loop with no `Kit`.
	make : Show.Parts -> Show
	make = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }| { stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }

	## The parts after the last draw. Pass the models and the stage to `Models.draw`.
	parts : Show -> Show.Parts
	parts = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }| { stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i }
}
