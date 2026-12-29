import assets.Library
import assets.Pack
import core.Asset
import core.Audio
import core.GpuDevice
import core.Io
import core.TextRaster
import draw.Models
import gpu.Gfx
import stage.Stage
import RoccoGpu

## The loads of an asset `Library`: files, textures, sounds and fonts.
RoccoAssets :: [].{

	## Where the loads go. `config` is that of the stage, and `handles` those of `Models`, with
	## the groups of the sheets that are loaded.
	To(s) : { screen : RoccoGpu.Screen(s), config : Stage.Config, sound : [NoSound, Sound(Audio(s))], handles : Models.Handles, sheet_kit : RoccoAssets.SheetKit }

	## `Models.sheet_kit`, or `no_sheets` in a game that draws no models.
	SheetKit : Stage.Config, Models.Handles, List({ sheet : Library.NewSheet, texture : U64 }) -> Gfx.Kit

	no_sheets : RoccoAssets.SheetKit
	no_sheets = |_, _, _| Gfx.no_kit

	## The texture of each sheet slot of the library, 0 for none. Start with `[]`.
	Sheets : List(U64)

	Done : { sheets : RoccoAssets.Sheets, handles : Models.Handles, loaded : Try(Library.Loaded, Str) }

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
	## `Library.finish`, and `handles` to `Models.draw` in the same write of the model. An error
	## has the path of the file.
	run! : RoccoAssets.To(s), RoccoAssets.Sheets, Library.Job => RoccoAssets.Done
	run! = |to, sheets, job| {
		device = to.screen.device
		free_clips!(to.sound, job.free.clips)
		var $sheets = sheets
		for slot in job.free.sheets {
			$sheets = clear!(device, $sheets, slot)
		}
		var $made = []
		var $problem = Ok({})
		for sheet in job.sheets {
			$sheets = clear!(device, $sheets, sheet.slot)
			match device.texture!({ width: sheet.width, height: sheet.height, format: format_of(sheet.format), usage: usage_of(sheet.format), dimension: D2Array, layers: sheet.layers, mips: sheet.levels, owner: App }, []) {
				Ok(t) => {
					$sheets = put($sheets, sheet.slot, t.id)
					$made = $made.append({ sheet, texture: t.id })
				}
				Err(e) => {
					$problem = Err(GpuDevice.message(e))
				}
			}
		}
		made = $made
		now = $sheets
		result = match $problem {
			Ok({}) => fill!(to, now, made, job)
			Err(text) => Err(text)
		}
		match result {
			Ok((handles, loaded)) => { sheets: now, handles, loaded: Ok(loaded) }
			Err(text) => { sheets: now, handles: to.handles, loaded: Err(text) }
		}
	}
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

fill! : RoccoAssets.To(s), RoccoAssets.Sheets, NewSheets, Library.Job => Try((Models.Handles, Library.Loaded), Str)
fill! = |to, sheets, made, job| {
	io = to.screen.device.host()
	var $files = []
	for path in job.files {
		match Asset.open!(io, path) {
			Ok(file) => {
				$files = $files.append(file)
			}
			Err(e) => {
				close_all!(io, $files)
				return Err(at_path(path, e))
			}
		}
	}
	files = $files
	result = load!(to, sheets, made, job, files)
	close_all!(io, files)
	result
}

load! : RoccoAssets.To(s), RoccoAssets.Sheets, NewSheets, Library.Job, List(Asset.File) => Try((Models.Handles, Library.Loaded), Str)
load! = |to, sheets, made, job, files| {
	device = to.screen.device
	io = device.host()
	for upload in job.uploads {
		match upload {
			Buffer({ pool, offset, from }) => {
				into = Range(RoccoGpu.buffer_of(buffer_in(to.handles, pool)), offset)
				Asset.upload!(device, slice_of(files, from), into) ? |e| at_slice(job, from, e)
			}
			Layer({ slot, layer, levels, from }) => {
				page = { ..RoccoGpu.texture_of(sheets.get(slot.to_u64()) ?? 0), width: 0, height: 0 }
				size = size_in(made, slot)
				into = if (from.codec == Picture) Rect(page, { layer, x: 0, y: 0, width: size.width, height: size.height, mips: levels > 1 }) else Levels(page, { layer, first: 0, count: levels })
				Asset.upload!(device, slice_of(files, from), into) ? |e| at_slice(job, from, e)
			}
		}
	}
	for font in job.fonts {
		# A host with no text engine draws the texts with the built-in font.
		match TextRaster.font!(io, font.name, slice_of(files, font.from)) {
			Ok({}) => {}
			Err(Unsupported(_)) => {}
			Err(e) => return Err(at_slice(job, font.from, e))
		}
	}
	var $data = []
	for from in job.keep {
		bytes = Asset.bytes!(io, slice_of(files, from)) ? |e| at_slice(job, from, e)
		$data = $data.append(bytes)
	}
	data = $data
	handles = if made.is_empty() {
		to.handles
	} else {
		groups = RoccoGpu.make!(to.screen, (to.sheet_kit)(to.config, to.handles, made)) ? GpuDevice.message
		Models.with_sheets(to.handles, made, groups)
	}
	clips = clips!(to.sound, job, files)?
	Ok((handles, { clips, data }))
}

# The ids of the sounds. With no audio they are 0, which is silent.
clips! : [NoSound, Sound(Audio(s))], Library.Job, List(Asset.File) => Try(List(U32), Str)
clips! = |sound, job, files|
	match sound {
		NoSound => Ok(job.sounds.map(|_| 0))
		Sound(audio) => {
			var $clips = []
			for s in job.sounds {
				mode = match s.mode {
					Memory => Decode
					Stream => Stream
				}
				match audio.load!(slice_of(files, s.from), mode) {
					Ok(clip) => {
						$clips = $clips.append(clip.id)
					}
					Err(e) => {
						free_clips!(sound, $clips)
						return Err(at_slice(job, s.from, e))
					}
				}
			}
			Ok($clips)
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

close_all! : Io(s), List(Asset.File) => {}
close_all! = |io, files| {
	for file in files {
		Asset.close!(io, file)
	}
}

clear! : GpuDevice(s), RoccoAssets.Sheets, U32 => RoccoAssets.Sheets
clear! = |device, sheets, slot|
	match sheets.get(slot.to_u64()) {
		Ok(id) if id != 0 => {
			device.free!(id)
			put(sheets, slot, 0)
		}
		_ => sheets
	}

put : RoccoAssets.Sheets, U32, U64 -> RoccoAssets.Sheets
put = |sheets, slot, id| {
	at = slot.to_u64()
	long = if (at < sheets.len()) sheets else sheets.concat(List.repeat(0, at + 1 - sheets.len()))
	long.set(at, id) ?? []
}

size_in : NewSheets, U32 -> { width : U32, height : U32 }
size_in = |made, slot| made.fold({ width: 0, height: 0 }, |size, m| if (m.sheet.slot == slot) { width: m.sheet.width, height: m.sheet.height } else size)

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

at_slice : Library.Job, Library.Slice, Asset.Error -> Str
at_slice = |job, from, e| at_path(job.files.get(from.file.to_u64()) ?? "", e)

expect put(put([], 2, 7), 0, 5) == [5, 0, 7]
expect at_path("a/b.pack", NotFound("x")) == "a/b.pack: not found: x"

entry_of : U32, U32, U32, U64 -> Pack.Entry
entry_of = |ids, model_joints, clip_joints, sockets| {
	socket = { joint: 0, x: 0, y: 0, z: 0, qx: 0, qy: 0, qz: 0, qw: 1 }
	model = { cx: 0, cy: 0, cz: 0, radius: 1, extent: 1, kind: 0, sheet: Pack.no_sheet, first_vertex: 0, skinned: model_joints > 0, casts: True, first_material: 0, first_joint: 0, joints: model_joints, lods: [], sockets: List.repeat(socket, sockets) }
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
