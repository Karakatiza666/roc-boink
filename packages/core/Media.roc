import Io

## The microphone, the camera and audio files, on every platform, over the host kinds 160
## to 169 (docs/gpu/DESIGN.md 5.3). A host with no media answers `NotHere` with the reason.
## A stream belongs to the task that opened it: when the task ends, the stream stops.
Media :: [].{

	## The camera of a `Request`: `None` for audio only, `Front`, `Back` or `Any`.
	Camera : [None, Front, Back, Any]

	## What `open!` captures. `device` is the id of a `Device` of `devices!`, or "" for the
	## default.
	Request : { audio : Bool, camera : Media.Camera, device : Str }

	## An open capture (a media stream). `url` is `boink-media:ID`: give it to `src` of a `<video>` or
	## `<audio>` for a preview. `width` and `height` are 0 for audio only.
	Capture : { id : U64, url : Str, width : U32, height : U32 }

	Recording : { id : U64 }

	## A recording or a photo. `file` is a picked-file id: `read_file!`, `file_url!`,
	## `digest_file!`, `save_copy!` and `Http.file_body` take it. `release_file!` frees it.
	## `ms` is the length of a recording (0 for a photo), `size` the number of bytes.
	Clip : { file : U32, mime : Str, ms : U64, size : U64 }

	## `Denied` the user refused, `NoDevice` there is no such device or the stream or
	## recording is gone, `NotHere` this host or page cannot (the reason), `Failed` any
	## other failure (the reason).
	Problem : [Denied, NoDevice, NotHere(Str), Canceled, Failed(Str)]

	Permission : [Granted, Denied, Ask, Unknown]

	Device : { kind : [Mic, Camera, Speaker], id : Str, label : Str }

	## The value of `onloadedmetadata` on `<audio>` and `<video>`: the length in seconds,
	## and the picture size (0 for audio).
	Info : { duration : F64, width : U32, height : U32 }

	## The default microphone.
	microphone : Media.Request
	microphone = { audio: Bool.True, camera: None, device: "" }

	## The front camera and the microphone.
	camera : Media.Request
	camera = { audio: Bool.True, camera: Front, device: "" }

	## Ask for a capture. The browser asks the user for permission first.
	open! : Io(s), Media.Request => Try(Media.Capture, Media.Problem)
	open! = |io, r| {
		audio = if (r.audio) "1" else "0"
		a = op!(io, 160, 0, "${audio}\t${camera_word(r.camera)}\t${r.device}")
		ok(a)?
		(width, height) = match a.text.split_on("\t") {
			[w, h] => (U32.from_str(w) ?? 0, U32.from_str(h) ?? 0)
			_ => (0, 0)
		}
		Ok({ id: a.num, url: "boink-media:${a.num.to_str()}", width, height })
	}

	## Stop the stream and its devices.
	close! : Io(s), Media.Capture => {}
	close! = |io, stream| {
		_ = op!(io, 164, stream.id, "")
		{}
	}

	## The next loudness of the audio of `stream`, 0 to 1. It waits about 50 ms, so a loop
	## of `level!` draws a meter.
	level! : Io(s), Media.Capture => Try(F64, Media.Problem)
	level! = |io, stream| {
		a = op!(io, 161, stream.id, "")
		ok(a)?
		Ok(F64.from_str(a.text) ?? 0)
	}

	## Start a recording of `stream`. `mime` is a hint such as "audio/webm", or "" for the
	## default of the host.
	record! : Io(s), Media.Capture, Str => Try(Media.Recording, Media.Problem)
	record! = |io, stream, mime| {
		a = op!(io, 162, stream.id, mime)
		ok(a)?
		Ok({ id: a.num })
	}

	## Stop `recording` and give it as a picked file.
	finish! : Io(s), Media.Recording => Try(Media.Clip, Media.Problem)
	finish! = |io, recording| clip(op!(io, 163, recording.id, ""))

	## A JPEG photo of the picture of `stream`. An audio stream gives `NotHere`.
	photo! : Io(s), Media.Capture => Try(Media.Clip, Media.Problem)
	photo! = |io, stream| clip(op!(io, 165, stream.id, "image/jpeg"))

	## The peak (0 to 255) of each of `buckets` equal parts of the picked audio file `file`,
	## to draw a waveform.
	waveform! : Io(s), U32, U64 => Try(List(U8), Media.Problem)
	waveform! = |io, file, buckets| {
		a = op!(io, 166, file.to_u64(), buckets.to_str())
		ok(a)?
		Ok(a.body)
	}

	## Play the sound at `url` and wait for its end. A canceled task stops the sound.
	play_sound! : Io(s), Str => Try({}, Media.Problem)
	play_sound! = |io, url| ok(op!(io, 167, 0, url))

	## Whether the app may use the microphone or the camera. `Unknown` also when the host
	## cannot say.
	permission! : Io(s), [Microphone, Camera] => Media.Permission
	permission! = |io, what| {
		name = match what {
			Microphone => "microphone"
			Camera => "camera"
		}
		a = op!(io, 168, 0, name)
		if a.status != 200 {
			Unknown
		} else {
			match a.text {
				"granted" => Granted
				"denied" => Denied
				"prompt" => Ask
				_ => Unknown
			}
		}
	}

	## The microphones, cameras and speakers. A label is "" before the permission is
	## granted.
	devices! : Io(s) => Try(List(Media.Device), Media.Problem)
	devices! = |io| {
		a = op!(io, 169, 0, "")
		ok(a)?
		Ok(Str.from_utf8_lossy(a.body).split_on("\n").map(device_of).keep_oks(|d| d))
	}

	## The `Info` of the data of a `loadedmetadata` event, "DURATION\tWIDTH\tHEIGHT". For the
	## html bind table. It also puts the mark that `boink build` looks for in the wasm.
	info : Str -> Media.Info
	info = |data| {
		parts = data.drop_prefix(mark).split_on("\t")
		{
			duration: F64.from_str(parts.get(0) ?? "") ?? 0,
			width: U32.from_str(parts.get(1) ?? "") ?? 0,
			height: U32.from_str(parts.get(2) ?? "") ?? 0,
		}
	}

	## The text of a media hole (`bind:paused` and the other binds of `<audio>` and `<video>`),
	## for the html bind table. It also puts the mark in the wasm, as `info` does.
	bind_text : Str -> Str
	bind_text = |text| text.drop_prefix(mark)
}

# `boink build` (zig/boink/src/site.zig) puts media.js in a web site only when the wasm holds
# this text. Longer than 11 bytes, so that it is not a small string.
mark : Str
mark = "boink:core.Media"

# A media operation. The mark goes as its bytes, which every host ignores.
op! : Io(s), U32, U64, Str => Io.Answer
op! = |io, kind, num, text| io.op!(kind, num, text, mark.to_utf8())

# The status of a media answer.
ok : Io.Answer -> Try({}, Media.Problem)
ok = |a|
	match a.status {
		200 => Ok({})
		2 => Err(Canceled)
		3 => Err(NotHere(a.text))
		4 => Err(NoDevice)
		5 => Err(Denied)
		_ => Err(Failed(a.text))
	}

# The answer of kinds 163 and 165: `num` the picked-file id, `text` "MIME\tMS\tSIZE".
clip : Io.Answer -> Try(Media.Clip, Media.Problem)
clip = |a| {
	ok(a)?
	parts = a.text.split_on("\t")
	Ok({
		file: a.num.to_u32_wrap(),
		mime: parts.get(0) ?? "",
		ms: U64.from_str(parts.get(1) ?? "") ?? 0,
		size: U64.from_str(parts.get(2) ?? "") ?? 0,
	})
}

camera_word : Media.Camera -> Str
camera_word = |camera|
	match camera {
		None => "none"
		Front => "front"
		Back => "back"
		Any => "any"
	}

# A line `KIND\tID\tLABEL` of kind 169. A kind that core does not know is skipped.
device_of : Str -> Try(Media.Device, [Unknown])
device_of = |line|
	match line.split_on("\t") {
		[kind_word, id, label] => {
			kind = match kind_word {
				"mic" => Mic
				"camera" => Camera
				"speaker" => Speaker
				_ => {
					return Err(Unknown)
				}
			}
			Ok({ kind, id, label })
		}
		_ => Err(Unknown)
	}
