import anim.Anim
import assets.Handle
import assets.Library
import assets.Look
import devmode.DevMode
import draw.Draw
import draw.Models
import draw.Pen
import input.Mapper
import rb.Store
import scene.Level
import sound.Sound
import sound.Speakers
import stage.Mood
import stage.Stage
import stream.Cells
import terrain.Terrain
import terrain.Water
import text.Book
import troops.Fallen
import troops.Troop
import troops.Troops
import Extra
import ShowArt

## What a frame shows and what it sounds like. `Kit` gives a `Show` to the function `show` of the
## game, which passes it through these methods. `eye` comes first.
##
## Each method is one call of an engine package. The functions `stage`, `models_with` and
## `speakers` reach the packages for the rest of what they can do. Pass them the values that the
## function needs as `c`: a function that captures nothing makes no allocation.
##
## Read `alpha`, `size`, `device` and `debugs` on a line before the chain that starts from the
## `Show`. A read inside of the chain keeps the frame in use, so each turn copies it. The lint of
## the engine reports it (rule L6).
Show :: { stage : Stage, models : Models, speakers : Speakers, library : Library, art : Show.Art, cells : Cells, alpha : F32, size : Stage.Size, device : Mapper.Device, groups : U64, extra : Extra }.{

	## The GPU objects of the models and of the book. `art.models()` and `art.sprites()` read them.
	Art : ShowArt

	Parts : { stage : Stage, models : Models, speakers : Speakers, library : Library, art : Show.Art, cells : Cells, alpha : F32, size : Stage.Size, device : Mapper.Device, groups : U64, extra : Extra }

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
	eye = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, at| {
		a2 = a.begin(at, f)
		b2 = b.begin(library, a2.eye_of())
		d2 = match at {
			Deep(camera) => d.hear3(camera)
			Plane({ x, y, zoom }) => d.hear_picture({ x, y, width: f.width.to_f32() / f.scale.max(0.01) / zoom.max(0.000001) })
			Field({ width, height }) => d.hear_picture({ x: width / 2, y: height / 2, width })
		}
		{ stage: a2, models: b2, speakers: d2, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }
	}

	## The light of a sky: a `.hdr` panorama of a pack, with `sky_map = true` in `[quality.desktop]`.
	## Call it in each `show`. The light is black until the pack is loaded.
	sky : Show, Handle.Data -> Show
	sky = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, panorama| {
		a2 = match library.data(panorama) {
			Ok(map) => a.sky(map)
			Err(NotReady) => a
		}
		{ stage: a2, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }
	}

	## The sun, the sky and the air of the picture: a `Picture` of the text files or a blend, such as
	## `Scenery.day.over(Scenery.night, w.dusk)`. Call it after `eye`. A later `light` replaces the sun or the sky.
	scenery : Show, m -> Show where [m.mood : m -> Mood, m.frame : m -> Mood.Frame]
	scenery = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, mood| {
		a2 = match DevMode.only(|{}| art.now()) {
			On(Changed(rows)) => a.mood(mood.mood().with_rows(rows))
			_ => a.mood(mood)
		}
		{ stage: a2, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }
	}

	## A lamp of the text files: `s.lamp(Scenery.street, { at, toward })`. `toward`: where a spot shines.
	lamp : Show, l, { at : { x : F32, y : F32, z : F32 }, toward : { x : F32, y : F32, z : F32 } } -> Show where [l.light : l, Mood.Now, { at : { x : F32, y : F32, z : F32 }, toward : { x : F32, y : F32, z : F32 } } -> Stage.Light]
	lamp = |s, kind, place| {
		one = kind.light(s.now(), place)
		s.light(one)
	}

	## For the look of water, which then changes in `boink dev`: `Scenery.pond.look(s.now())`.
	now : Show -> Mood.Now
	now = |s|
		match DevMode.only(|{}| s.art.now()) {
			On(changed) => changed
			Off => Built
		}

	light : Show, Stage.Light -> Show
	light = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, l| {
		a2 = a.light(l)
		# The view then has the light of this lamp too, so the casters in it are drawn.
		seen = match l {
			Spot(p) if p.casts => b.seen_by(a2.eye_of())
			_ => b
		}
		{ stage: a2, models: seen, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }
	}

	## The models of a store, between the last two steps.
	models : Show, Store(e) -> Show where [e.pose3 : e -> Store.Pose3, e.look : e -> Look]
	models = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, all| { stage: a, models: b.batch(all, e), speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }

	## The animated models of a store.
	actors : Show, Store(e) -> Show where [e.pose3 : e -> Store.Pose3, e.look : e -> Look, e.anim : e -> Anim]
	actors = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, all| { stage: a, models: b.actors(all, e), speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }

	## One model that is in no store.
	model : Show, Look, Store.Pose3 -> Show
	model = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, look, at| { stage: a, models: b.one(look, at), speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }

	## The sprites of a store. `depth` orders the stores: a store with a larger one lies behind.
	sprites : Show, F32, Store(e) -> Show where [e.pose : e -> Store.Pose, e.draw : e, Pen, Store.Pose -> Pen]
	sprites = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, depth, all| { stage: Draw.batch(a, art.sprites(), Blend(depth), all, e), models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }

	## The sprites and texts of a store in 3D, such as names above heads. They face the camera.
	sprites3 : Show, F32, Store(e) -> Show where [e.pose3 : e -> Store.Pose3, e.draw3 : e, Pen, Store.Pose3 -> Pen]
	sprites3 = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, depth, all| { stage: Draw.batch3(a, art.sprites(), Blend(depth), all, e), models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }

	## Which names of `labels` show, see `Draw.Labels`.
	Labels : { solid : F32, gone : F32, most : U64 }

	## Solid up to 12 units from the camera, gone at 30, and the nearest 40.
	near_labels : Show.Labels
	near_labels = { solid: 12, gone: 30, most: 40 }

	## `sprites3` for names over heads: far names fade out, at most `most` show, and a nearer name
	## lies over a farther one. `s.labels(Show.near_labels, w.people)`
	labels : Show, Show.Labels, Store(e) -> Show where [e.pose3 : e -> Store.Pose3, e.draw3 : e, Pen, Store.Pose3 -> Pen]
	labels = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, shown, all| { stage: Draw.labels3(a, art.sprites(), all, e, shown), models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }

	## Texts, numbers and images on the screen, in CSS pixels from the top left corner. `c` has the
	## values that `f` shows.
	hud : Show, c, (Pen, c -> Pen) -> Show
	hud = |s, c, f| s.paint(Screen, c, f)

	## `hud` for any phase of the picture, such as `Over` for marks in the world.
	paint : Show, Stage.Phase, c, (Pen, c -> Pen) -> Show
	paint = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, phase, c, go| { stage: Draw.paint(a, art.sprites(), phase, c, go), models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }

	## Show the picture of the second image in the place of the first, such as another button.
	show_as : Show, Book.Image, Book.Image -> Show
	show_as = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, first, second| { stage: Draw.show_as(a, art.sprites(), first, second), models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }

	## What the entities of a store sound like in this frame. `tag`, below 63, tells stores apart.
	voices : Show, U64, Store(e) -> Show where [e.pose : e -> Store.Pose, e.voice : e -> Speakers.Voice]
	voices = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, tag, all| { stage: a, models: b, speakers: d.batch(library, tag, all, e), library, art, cells, alpha: e, size: f, device: h, groups: i, extra }

	voices3 : Show, U64, Store(e) -> Show where [e.pose3 : e -> Store.Pose3, e.voice : e -> Speakers.Voice]
	voices3 = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, tag, all| { stage: a, models: b, speakers: d.batch3(library, tag, all, e), library, art, cells, alpha: e, size: f, device: h, groups: i, extra }

	## The music. Another track fades over one second.
	music : Show, Sound -> Show
	music = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, song| { stage: a, models: b, speakers: d.music(library, 0, Track(song, { fade_ns: 1000000000, start: Now })), library, art, cells, alpha: e, size: f, device: h, groups: i, extra }

	## Any call of `Stage`, `Draw`, `Particles` or another package that draws. `f` gets `alpha`.
	stage : Show, c, (Stage, c, F32 -> Stage) -> Show
	stage = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, c, go| { stage: go(a, c, e), models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }

	models_with : Show, c, (Models, c, F32 -> Models) -> Show
	models_with = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, c, go| { stage: a, models: go(b, c, e), speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }

	speakers : Show, c, (Speakers, Library, c, F32 -> Speakers) -> Show
	speakers = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, c, go| { stage: a, models: b, speakers: go(d, library, c, e), library, art, cells, alpha: e, size: f, device: h, groups: i, extra }

	## The cells of a streamed world, for `stage`: `s.stage_cells(c, |stage, cells, c, alpha| ..)`.
	stage_cells : Show, c, (Stage, Cells, c, F32 -> Stage) -> Show
	stage_cells = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, c, go| { stage: go(a, cells, c, e), models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }

	## The ground of a streamed world: the tiles of `ground` in the field `stream` of the spec.
	terrain : Show -> Show
	terrain = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }| {
		({ grounds, crowds, panels }, place) = extra.take()
		# `replace` gives the terrain away with its lists, so `draw` changes them in place. After
		# `first` the list still holds them, and each turn copies them.
		match grounds.replace(0, no_ground) {
			Ok({ list, prev }) => {
				(drawn, a2) = prev.draw(a, cells)
				{ stage: a2, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra: place.put({ grounds: list.set(0, drawn) ?? [], crowds, panels }) }
			}
			Err(_) => crash "Show.terrain: the spec has no `ground: Kit.ground(..)` in its field `stream`"
		}
	}

	## `terrain` for a ground of `Kit.painted_ground`.
	painted_terrain : Show -> Show
	painted_terrain = |show| with_tiles(Show.terrain(show), |ground, s| ground.paint_tiles(s))

	## `terrain` for a ground of `Kit.textured_ground`. `of` has its materials, as in
	## `s.textured_terrain(Soils.ground)`. Until its pack is there, the ground has the colours of its cells.
	textured_terrain : Show, Handle.Model -> Show
	textured_terrain = |show, of| {
		soils = match show.library.models_of().get(show.library.row_of(of.id).to_u64()) {
			Ok(row) if row.live and of.id != 0 => { group: Models.sheet_group(show.art.models(), row.sheet), row: row.material0 }
			_ => { group: 0, row: 0 }
		}
		with_tiles(Show.terrain(show), |ground, s| ground.soil_tiles(s, soils))
	}

	## The water on the ground, after `terrain`: the bodies of `Water` of the package `terrain`. The
	## field `stream` of the spec has `water: Kit.water`. `now_ns` moves the ripples: the time of the game.
	water : Show, List(Water.Body), U64 -> Show
	water = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, bodies, now_ns| {
		a2 = match extra.get().grounds.first() {
			Ok(ground) => Water.draw(ground, a, cells, bodies, now_ns)
			Err(_) => crash "Show.water: the spec has no `ground: Kit.ground(..)` in its field `stream`"
		}
		{ stage: a2, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }
	}

	## Write a part of the paint of the ground again (`Terrain.repaint`): after a change of the
	## areas, or rows of amounts such as snow.
	repaint_ground : Show, U64, List(U8) -> Show
	repaint_ground = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, offset, bytes| {
		(a2, extra2) = repainted(a, extra, |ground, s| ground.repaint(s, offset, bytes))
		{ stage: a2, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra: extra2 }
	}

	## `repaint_ground` for data that show another ground only inside of these boxes in metres, as
	## `Areas.Built.changed` gives them: only the tiles there are drawn again. Call it in each `show`
	## with the number of changes so far. It writes once for each number, also when a picture shows
	## more than one step.
	repaint_ground_in : Show, U64, List({ min : { x : F32, z : F32 }, max : { x : F32, z : F32 } }), U64, List(U8) -> Show
	repaint_ground_in = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, version, boxes, offset, bytes| {
		(a2, extra2) = repainted(a, extra, |ground, s| ground.repaint_in(s, version, boxes, offset, bytes))
		{ stage: a2, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra: extra2 }
	}

	## Other heights for the ground of `Kit.made_land` inside of these boxes in metres, as
	## `Heights.changed` of the package `areas` gives them. Only the tiles there are made again, one in a
	## turn, and an old one stays until then. Call it in each `show` with the number of changes so far: the
	## same number again does nothing.
	remake_ground : Show, U64, List({ min : { x : F32, z : F32 }, max : { x : F32, z : F32 } }), (F32, F32 -> F32) -> Show
	remake_ground = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, version, boxes, height| {
		({ grounds, crowds, panels }, place) = extra.take()
		match grounds.replace(0, no_ground) {
			Ok({ list, prev }) => {
				(ground, asked) = prev.reground(cells, version, boxes, height)
				{ stage: a, models: b, speakers: d, library, art, cells: asked, alpha: e, size: f, device: h, groups: i, extra: place.put({ grounds: list.set(0, ground) ?? [], crowds, panels }) }
			}
			Err(_) => crash "Show.remake_ground: the spec has no `stream: Kit.made_land(..)`"
		}
	}

	## The figures of a store, for a crowd of thousands: `Troops` of the package `troops`. The spec
	## has `troops: Kit.troops(..)`.
	troops : Show, Store(e) -> Show where [e.pose3 : e -> Store.Pose3, e.troop : e -> Troop]
	troops = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, all| {
		({ grounds, crowds, panels }, place) = extra.take()
		match crowds.replace(0, no_crowd) {
			Ok({ list, prev }) => {
				view = a.eye_of()
				{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra: place.put({ grounds, crowds: list.set(0, prev.batch(library, view, all, e)) ?? [], panels }) }
			}
			Err(_) => crash no_troops
		}
	}

	## The bodies on the field, which no step reads: `Fallen` of the package `troops`.
	fallen : Show, Fallen -> Show
	fallen = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }, bodies| {
		({ grounds, crowds, panels }, place) = extra.take()
		match crowds.replace(0, no_crowd) {
			Ok({ list, prev }) => {
				(known, a2) = prev.fallen(a, library, bodies)
				{ stage: a2, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra: place.put({ grounds, crowds: list.set(0, known) ?? [], panels }) }
			}
			Err(_) => crash no_troops
		}
	}

	## The plain things of a level, such as its floors and walls.
	level : Show, Level.Built(k) -> Show
	level = |s, built| s.models_with(built, |all, plain, _| plain.scenery(all, Models.one))

	## The height of the ground at (x, z), for a camera or an effect. `Pending`: the ground is not loaded
	## there, because level 0 is near the eye and near the simulation only. `Empty`: the world has none.
	height_at : Show, F32, F32 -> Try(F32, [Pending, Empty])
	height_at = |s, x, z| Terrain.height_at(s.cells, s.cells.edge(), x, z)

	## The cells of a streamed world that failed to load, for a message to the player: how many are
	## asked for again, and for how long the oldest one is missing. A step that needs one of them waits.
	trouble : Show -> { retrying : U32, seconds : F32 }
	trouble = |s| s.cells.trouble()

	## For a loop with no `Kit`.
	make : Show.Parts -> Show
	make = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }| { stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }

	## The parts after the last draw. Pass the models and the stage to `Models.draw`.
	parts : Show -> Show.Parts
	parts = |{ stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }| { stage: a, models: b, speakers: d, library, art, cells, alpha: e, size: f, device: h, groups: i, extra }
}

# The ground after a write into its paint, which stays for the next frame.
with_tiles : Show, (Terrain, Stage -> (Terrain, Stage)) -> Show
with_tiles = |{ stage: a, models, speakers, library, art, cells, alpha, size, device, groups, extra: old }, draw| {
	(stage, extra) = repainted(a, old, draw)
	{ stage, models, speakers, library, art, cells, alpha, size, device, groups, extra }
}

repainted : Stage, Extra, (Terrain, Stage -> (Terrain, Stage)) -> (Stage, Extra)
repainted = |stage, extra, write| {
	({ grounds, crowds, panels }, place) = extra.take()
	match grounds.replace(0, no_ground) {
		Ok({ list, prev }) => {
			(ground, written) = write(prev, stage)
			(written, place.put({ grounds: list.set(0, ground) ?? [], crowds, panels }))
		}
		Err(_) => crash "Show.repaint_ground: the spec has no `ground: Kit.ground(..)` in its field `stream`"
	}
}

no_ground : Terrain
no_ground = Terrain.new({ edge: 1, slots: 0, materials: [{ colour: 0, rough: 1 }] })

no_crowd : Troops
no_crowd = Troops.none

no_troops : Str
no_troops = "Show.troops and Show.fallen: the spec has no `troops: Kit.troops(..)`"

expect {
	parts = { ..Stage.no_parts, records: 9, frame: 6, view_group: 7, lit_group: 8 }
	made = { pipelines: [101, 102, 103], buffers: [201, 202, 203, 204, 205, 206], textures: [401], samplers: [501], groups: [301, 302, 303] }
	ground = Terrain.new({ edge: 1, slots: 1, materials: [{ colour: 0, rough: 1 }] }).install_painted(made, parts, { data: List.repeat(0, 16), level: 512 })
	stage = Stage.new(Stage.flat).install(parts).turn()
	writes = |s| s.finish().commands().len() > stage.finish().commands().len()
	(once, extra) = repainted(stage, Extra.new({ grounds: [ground], crowds: [], panels: [] }), |g, s| g.repaint(s, 0, [1, 2, 3, 4]))
	(twice, _) = repainted(stage, extra, |g, s| g.repaint_in(s, 1, [], 4, [5, 6, 7, 8]))
	writes(once) and writes(twice)
}
