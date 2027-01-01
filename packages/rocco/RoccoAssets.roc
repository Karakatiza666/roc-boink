import assets.Library
import assets.Pack
import core.Asset
import core.Audio
import core.GpuDevice
import core.Io
import core.Lens
import core.TextRaster
import draw.Models
import gpu.Gfx
import stage.Stage
import RoccoGpu

## The loads of an asset `Library`: files, textures, sounds and fonts.
RoccoAssets :: [].{

	## Where the loads go. `config` is that of the stage, and `handles` those of `Models`.
	## `branches` is the place in the model for the loads that run side by side. `open!` opens a file
	## of a job, `Asset.open!` without it: a tool can load the packs of another app with it.
	To(s) : { screen : RoccoGpu.Screen(s), config : Stage.Config, sound : [NoSound, Sound(Audio(s))], handles : Models.Handles, sheet_kit : RoccoAssets.SheetKit, branches : Lens(s, List(RoccoAssets.Branch)), open! ?: Io(s), Str => Try(Asset.File, Asset.Error) }

	## `Models.sheet_kit`, or `no_sheets` in a game that draws no models.
	SheetKit : Stage.Config, Models.Handles, List({ sheet : Library.NewSheet, texture : U64 }), F32 -> Gfx.Kit

	no_sheets : RoccoAssets.SheetKit
	no_sheets = |_, _, _, _| Gfx.no_kit

	## The groups of sheets, for `Models.with_sheets`.
	Groups : { sheets : List({ sheet : Library.NewSheet, texture : U64 }), made : Gfx.Made }

	Done : { loaded : Library.Loaded, groups : RoccoAssets.Groups }

	## Tasks with the name `key` that run side by side: how many still run, and the first problem.
	Branch : { key : Str, left : U64, result : Try({}, Str) }

	## Note one more branch with this key.
	started : List(RoccoAssets.Branch), Str -> List(RoccoAssets.Branch)
	started = |list, key|
		if (list.any(|b| b.key == key)) list.map(|b| if (b.key == key) { ..b, left: b.left + 1 } else b) else list.append({ key, left: 1, result: Ok({}) })

	ended : List(RoccoAssets.Branch), Str, Try({}, Str) -> List(RoccoAssets.Branch)
	ended = |list, key, result|
		list.map(|b| if (b.key == key) { key, left: b.left.minus_saturated(1), result: if (b.result.is_ok()) result else b.result } else b)

	## How many branches with this key run.
	running : List(RoccoAssets.Branch), Str -> U64
	running = |list, key| list.fold(0, |n, b| if (b.key == key) b.left else n)

	## Start `work!` beside this task. `join!` with the same key waits for it. A branch with the
	## same `task` is canceled first, and "" cancels none.
	branch! : Io(s), Lens(s, List(RoccoAssets.Branch)), Str, Str, (Io(s) => Try({}, Str)) => {}
	branch! = |io, place, key, task, work!| {
		note!(io, place, key, Starts)
		io.latest!(
			task,
			|own| {
				result = work!(own)
				note!(own, place, key, Ends(result))
				Ok({})
			},
		)
	}

	## Wait for all branches with this key, and give the first problem.
	join! : Io(s), Lens(s, List(RoccoAssets.Branch)), Str => Try({}, Str)
	join! = |io, place, key| {
		result = io.when!(|m| result_of(place.read(m), key)) ?? Err("canceled")
		note!(io, place, key, Joined)
		result
	}

	## Whether a game that runs with the index `old` can take the packs of the index `new`: the
	## same packs with the same asset names, and each model and clip with its skeleton. The error
	## names the pack and what differs.
	fits : List(U8), List(U8) -> Try({}, Str)
	fits = |old, new| {
		before = Pack.read_index(old) ? |BadIndex(why)| why
		after = Pack.read_index(new) ? |BadIndex(why)| why
		misfit(before.packs, after.packs)
	}

	## The bytes of a whole file of the assets. The error has the path.
	file! : Io(s), Str => Try(List(U8), Str)
	file! = |io, path| {
		file = Asset.open!(io, path) ? |e| at_path(path, e)
		bytes = Asset.bytes!(io, Asset.whole(file))
		Asset.close!(io, file)
		bytes.map_err(|e| at_path(path, e))
	}

	## Do a job of `Library.next`, which `Library.begin` has taken. Give `loaded` to
	## `Library.finish`, and `groups` to `Models.with_sheets` in the same write of the model. An
	## error has the path of the file, and then nothing of the job stays on the device.
	run! : RoccoAssets.To(s), Io(s), Library.Job => Try(RoccoAssets.Done, Str)
	run! = |to, io, job| {
		device = to.screen.device
		RoccoAssets.free_clips!(to.sound, job.free.clips)
		RoccoAssets.free!(device, job.free.textures)
		var $sheets = []
		var $problem = Ok({})
		for sheet in job.sheets {
			match device.texture!({ width: sheet.width, height: sheet.height, format: format_of(sheet.format), usage: usage_of(sheet.format), dimension: D2Array, layers: sheet.layers, mips: sheet.levels, owner: App }, []) {
				Ok(t) => {
					$sheets = $sheets.append({ sheet, texture: t.id })
				}
				Err(e) => {
					$problem = Err(GpuDevice.message(e))
				}
			}
		}
		sheets = $sheets
		result = match $problem {
			Ok({}) => with_groups!(to, sheets, load!(to, io, "pack ${job.ticket.to_str()}", sheets, job.files, job.uploads, job.sounds, job.fonts, job.keep))
			Err(text) => Err(text)
		}
		if result.is_err() {
			RoccoAssets.free!(device, sheets.map(|s| s.texture))
		}
		result
	}

	## Load the large levels of a job of `Library.next_detail`.
	run_detail! : RoccoAssets.To(s), Io(s), Library.Detail => Try({}, Str)
	run_detail! = |to, io, job|
		load!(to, io, "detail ${job.ticket.to_str()} ${job.index.to_str()}", job.sheets, job.files, job.uploads, [], [], []).map_ok(|_| {})

	no_groups : RoccoAssets.Groups
	no_groups = { sheets: [], made: { pipelines: [], buffers: [], textures: [], samplers: [], groups: [] } }

	## The groups of `sheets` with this `blur` of `Models.sheet_kit`.
	groups! : RoccoAssets.To(s), List({ sheet : Library.NewSheet, texture : U64 }), F32 => Try(RoccoAssets.Groups, Str)
	groups! = |to, sheets, blur| {
		kit = (to.sheet_kit)(to.config, to.handles, sheets, blur)
		# The shape of the groups is that of the first pipeline of `Models`.
		made = match to.handles.kinds.first() {
			Ok(first) => RoccoGpu.make_with!(to.screen, kit, [RoccoGpu.pipeline_of(first.main)]) ? GpuDevice.message
			Err(_) => { pipelines: [], buffers: [], textures: [], samplers: [], groups: [] }
		}
		# A group keeps its samplers.
		RoccoAssets.free!(to.screen.device, made.samplers)
		Ok({ sheets, made })
	}

	free! : GpuDevice(s), List(U64) => {}
	free! = |device, ids| {
		for id in ids {
			device.free!(id)
		}
	}

	free_clips! : [NoSound, Sound(Audio(s))], List(U32) => {}
	free_clips! = |sound, clips|
		match sound {
			NoSound => {}
			Sound(audio) => {
				for id in clips {
					audio.free!({ id, ns: 0, channels: 0 })
				}
			}
		}
}

# The one write of the branches: the compiler makes a copy of a write for each function that it gets.
note! : Io(s), Lens(s, List(RoccoAssets.Branch)), Str, [Starts, Ends(Try({}, Str)), Joined] => {}
note! = |io, place, key, news|
	io.write!(
		|m|
			place.modify(
				m,
				|list|
					match news {
						Starts => RoccoAssets.started(list, key)
						Ends(result) => RoccoAssets.ended(list, key, result)
						Joined => list.drop_if(|b| b.key == key)
					},
			),
	)

result_of : List(RoccoAssets.Branch), Str -> Try(Try({}, Str), [Waits])
result_of = |list, key|
	match list.find_first(|b| b.key == key) {
		Ok(b) => if (b.left == 0) Ok(b.result) else Err(Waits)
		Err(_) => Ok(Err("canceled"))
	}

expect {
	two = [] |> RoccoAssets.started("a") |> RoccoAssets.started("b") |> RoccoAssets.started("a")
	one = RoccoAssets.ended(two, "a", Err("x"))
	both = RoccoAssets.ended(one, "a", Err("y"))
	result_of(two, "a") == Err(Waits) and result_of(one, "a") == Err(Waits) and result_of(both, "a") == Ok(Err("x"))
		and result_of(both, "b") == Err(Waits) and result_of(RoccoAssets.ended(both, "b", Ok({})), "b") == Ok(Ok({}))
		and RoccoAssets.running(two, "a") == 2 and RoccoAssets.running(both, "a") == 0 and RoccoAssets.running([], "a") == 0
}

misfit : List(Pack.Entry), List(Pack.Entry) -> Try({}, Str)
misfit = |before, after| {
	var $i = 0.U64
	for old in before {
		new = after.get($i) ? |_| "pack ${old.name} is gone"
		if new.name != old.name or new.ids != old.ids {
			return Err("pack ${old.name}: the names of its assets differ")
		}
		if new.models.map(|m| { joints: m.joints, skinned: m.skinned, sockets: m.sockets.len() }) != old.models.map(|m| { joints: m.joints, skinned: m.skinned, sockets: m.sockets.len() }) {
			return Err("pack ${old.name}: the skeleton or a socket of a model differs")
		}
		if new.clips.map(|c| c.joints) != old.clips.map(|c| c.joints) {
			return Err("pack ${old.name}: the skeleton of a clip differs")
		}
		$i = $i + 1
	}
	Ok({})
}

NewSheets : List({ sheet : Library.NewSheet, texture : U64 })

Filled : { clips : List(U32), data : List(List(U8)) }

with_groups! : RoccoAssets.To(s), NewSheets, Try(Filled, Str) => Try(RoccoAssets.Done, Str)
with_groups! = |to, sheets, filled| {
	{ clips, data } = filled?
	match RoccoAssets.groups!(to, sheets, 1) {
		Ok(groups) => Ok({ loaded: { clips, data, textures: sheets.map(|s| s.texture) }, groups })
		Err(text) => {
			RoccoAssets.free_clips!(to.sound, clips)
			Err(text)
		}
	}
}

# Open the files `paths`, take from them what a job needs, and close them. Packs and large levels
# share this function, so that a game has its code once.
load! : RoccoAssets.To(s), Io(s), Str, NewSheets, List(Str), List(Library.Upload), List({ from : Library.Slice, mode : Pack.Mode }), List({ name : Str, from : Library.Slice }), List(Library.Slice) => Try(Filled, Str)
load! = |to, io, key, sheets, paths, uploads, sounds, fonts, keep| {
	open! = to.?open! ?? Asset.open!
	var $files = []
	var $problem = Ok({})
	for path in paths {
		match $problem {
			Err(_) => {}
			Ok({}) =>
				match open!(io, path) {
					Ok(file) => {
						$files = $files.append(file)
					}
					Err(e) => {
						$problem = Err(at_path(path, e))
					}
				}
		}
	}
	files = $files
	opened : Try({}, Str)
	opened = $problem
	result = match opened {
		Ok({}) => fill!(to, io, key, sheets, paths, uploads, sounds, fonts, keep, files)
		Err(text) => Err(text)
	}
	for file in files {
		Asset.close!(io, file)
	}
	result
}

fill! : RoccoAssets.To(s), Io(s), Str, NewSheets, List(Str), List(Library.Upload), List({ from : Library.Slice, mode : Pack.Mode }), List({ name : Str, from : Library.Slice }), List(Library.Slice), List(Asset.File) => Try(Filled, Str)
fill! = |to, io, key, sheets, paths, uploads, sounds, fonts, keep, files| {
	uploads!(to, io, key, sheets, paths, uploads, files)?
	for font in fonts {
		# A host with no text engine draws the texts with the built-in font.
		match TextRaster.font!(io, font.name, slice_of(files, font.from)) {
			Ok({}) => {}
			Err(Unsupported(_)) => {}
			Err(e) => return Err(at_slice(paths, font.from, e))
		}
	}
	var $data = []
	for from in keep {
		bytes = Asset.bytes!(io, slice_of(files, from)) ? |e| at_slice(paths, from, e)
		$data = $data.append(bytes)
	}
	data = $data
	clips = clips!(to.sound, sounds, paths, files)?
	Ok({ clips, data })
}

# The most uploads of a job at the same time. The host decodes with a few workers and has one queue
# for the GPU, so more uploads only wait there.
most_uploads : U64
most_uploads = 6

# Do the uploads, `most_uploads` side by side. All have ended after it, also after an error.
uploads! : RoccoAssets.To(s), Io(s), Str, NewSheets, List(Str), List(Library.Upload), List(Asset.File) => Try({}, Str)
uploads! = |to, io, key, sheets, paths, uploads, files|
	if uploads.is_empty() {
		Ok({})
	} else {
		lanes = uploads.len().min(most_uploads)
		start_lanes!(to, io, key, sheets, paths, uploads, files, 0, lanes)
		RoccoAssets.join!(io, to.branches, key)
	}

start_lanes! : RoccoAssets.To(s), Io(s), Str, NewSheets, List(Str), List(Library.Upload), List(Asset.File), U64, U64 => {}
start_lanes! = |to, io, key, sheets, paths, uploads, files, at, lanes|
	if at < lanes {
		RoccoAssets.branch!(io, to.branches, key, "", |_| lane!(to, sheets, paths, uploads, files, at, lanes))
		start_lanes!(to, io, key, sheets, paths, uploads, files, at + 1, lanes)
	} else {
		{}
	}

# Each `step`th upload from `at` on, one after another.
lane! : RoccoAssets.To(s), NewSheets, List(Str), List(Library.Upload), List(Asset.File), U64, U64 => Try({}, Str)
lane! = |to, sheets, paths, uploads, files, at, step|
	match uploads.get(at) {
		Ok(upload) => {
			upload!(to, sheets, paths, upload, files)?
			lane!(to, sheets, paths, uploads, files, at + step, step)
		}
		Err(_) => Ok({})
	}

upload! : RoccoAssets.To(s), NewSheets, List(Str), Library.Upload, List(Asset.File) => Try({}, Str)
upload! = |to, sheets, paths, upload, files| {
	(slice, into) = match upload {
		Buffer({ pool, offset, from }) => (from, Range(RoccoGpu.buffer_of(buffer_in(to.handles, pool)), offset))
		Layer({ slot, layer, first, levels, from }) => {
			{ texture, width, height } = sheet_in(sheets, slot)
			page = RoccoGpu.texture_of(texture)
			(from, if (from.codec == Picture) Rect(page, { layer, x: 0, y: 0, width, height, mips: levels > 1 }) else Levels(page, { layer, first, count: levels }))
		}
	}
	Asset.upload!(to.screen.device, slice_of(files, slice), into).map_err(|e| at_slice(paths, slice, e))
}

# The ids of the sounds. With no audio they are 0, which is silent.
clips! : [NoSound, Sound(Audio(s))], List({ from : Library.Slice, mode : Pack.Mode }), List(Str), List(Asset.File) => Try(List(U32), Str)
clips! = |sound, sounds, paths, files|
	match sound {
		NoSound => Ok(sounds.map(|_| 0))
		Sound(audio) => {
			var $clips = []
			for s in sounds {
				mode = match s.mode {
					Memory => Decode
					Stream => Stream
				}
				match audio.load!(slice_of(files, s.from), mode) {
					Ok(clip) => {
						$clips = $clips.append(clip.id)
					}
					Err(e) => {
						RoccoAssets.free_clips!(sound, $clips)
						return Err(at_slice(paths, s.from, e))
					}
				}
			}
			Ok($clips)
		}
	}

sheet_in : NewSheets, U32 -> { texture : U64, width : U32, height : U32 }
sheet_in = |sheets, slot|
	match sheets.find_first(|s| s.sheet.slot == slot) {
		Ok({ sheet, texture }) => { texture, width: sheet.width, height: sheet.height }
		Err(_) => { texture: 0, width: 0, height: 0 }
	}

slice_of : List(Asset.File), Library.Slice -> Asset.Slice
slice_of = |files, s| { file: files.get(s.file.to_u64()) ?? { id: 0, len: 0 }, at: s.at, len: s.len, size: s.size, codec: s.codec }

buffer_in : Models.Handles, Pack.Pool -> U64
buffer_in = |h, pool|
	match pool {
		Vertices => h.vertices
		Skinned => h.skinned
		Indices => h.indices
		Materials => h.materials
		Joints => h.joints
		Keys => h.keys
	}

# The host draws the smaller levels of a decoded picture, so its texture is also a target.
usage_of : Pack.Format -> List(GpuDevice.TextureUsage)
usage_of = |f|
	match f {
		Rgba8 | Rgba8Srgb => [Sampled, CopyDst, Target]
		_ => [Sampled, CopyDst]
	}

format_of : Pack.Format -> GpuDevice.Format
format_of = |f|
	match f {
		Rgba8 => Rgba8
		Rgba8Srgb => Rgba8Srgb
		Bc5 => Bc5
		Bc7 => Bc7
		Bc7Srgb => Bc7Srgb
		Astc4x4 => Astc4x4
		Astc4x4Srgb => Astc4x4Srgb
		EacRg11 => EacRg11
	}

at_path : Str, Asset.Error -> Str
at_path = |path, e| "${path}: ${Asset.message(e)}"

at_slice : List(Str), Library.Slice, Asset.Error -> Str
at_slice = |paths, from, e| at_path(paths.get(from.file.to_u64()) ?? "", e)

expect at_path("a/b.pack", NotFound("x")) == "a/b.pack: not found: x"

entry_of : U32, U32, U32, U64 -> Pack.Entry
entry_of = |ids, model_joints, clip_joints, sockets| {
	socket = { joint: 0, x: 0, y: 0, z: 0, qx: 0, qy: 0, qz: 0, qw: 1 }
	model = { cx: 0, cy: 0, cz: 0, radius: 1, extent: 1, kind: 0, sheet: Pack.no_sheet, first_vertex: 0, skinned: model_joints > 0, casts: True, first_material: 0, first_joint: 0, joints: model_joints, hero_reach: 0, hero_tint: 0, lods: [], sockets: List.repeat(socket, sockets) }
	clip = { seconds: 1, loops: True, joints: clip_joints, keys_per_second: 30, first_key: 0, samples: 1, extent: 1, markers: [] }
	{ name: "p", ids, needs: [], files: [], blocks: [], sheets: [], models: [model], images: [], sounds: [], fonts: [], clips: [clip], data: [] }
}

old_entry : Pack.Entry
old_entry = entry_of(1, 4, 4, 1)

expect misfit([old_entry], [old_entry]) == Ok({})
# A pack that the game does not have yet.
expect misfit([old_entry], [old_entry, entry_of(9, 0, 0, 0)]) == Ok({})
expect misfit([old_entry], []) == Err("pack p is gone")
expect misfit([old_entry], [entry_of(2, 4, 4, 1)]) == Err("pack p: the names of its assets differ")
expect misfit([old_entry], [entry_of(1, 5, 4, 1)]) == Err("pack p: the skeleton or a socket of a model differs")
expect misfit([old_entry], [entry_of(1, 4, 4, 0)]) == Err("pack p: the skeleton or a socket of a model differs")
expect misfit([old_entry], [entry_of(1, 4, 5, 1)]) == Err("pack p: the skeleton of a clip differs")
expect RoccoAssets.fits([1], [1]).is_err()
