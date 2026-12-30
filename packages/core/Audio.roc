import Io
import Asset

## Sound. The host has one mixer for the app. A task loads clips. `play!` plays one from a task
## or a handler, and a frame loop posts the commands below to `port` with `Encoder.post`. The
## state of the mixer is `Frame.Input.audio`. A host with no audio answers `Unsupported` to
## `open!` and ignores posts.
##
## ```roc
## audio = Audio.open!(io, [])?
## file = Asset.open!(io, "click.ogg")?
## click = audio.load!(Asset.whole(file), Auto)?
## Asset.close!(io, file)
## audio.play!(click, { gain: 0.5 })
## ```
##
## The wire: `Io.op!` kinds 153 to 156. The statuses are those of `Asset`.
##
## | Kind | Call | `num` | `text` | `body` | Answer |
## | --- | --- | --- | --- | --- | --- |
## | 153 | `open!` | 0 | the mark | the buses | `num` the port, 0x80000001 |
## | 154 | `load!` | the file | `SLICE TAB MODE`, MODE 0 auto, 1 decode, 2 stream | | `num` the clip, `text` `NS TAB CHANNELS` |
## | 155 | `free!` | the clip | | | none, the call does not wait |
## | 156 | `send!` | the port | | the commands | none, the call does not wait |
##
## ## Commands
##
## Words, little-endian: contract 1, then records. The header of a record has the op in the low 16
## bits and the length in words, header included, in the high 16. A longer record has the long
## form of `Encoder`. A mixer skips an op that it does not know. Times are ns of the mixer's
## clock (`Frame.Input.audio.clock_ns`), and time 0 is now.
##
## | Header | Words after it |
## | --- | --- |
## | 0x0014_0001 play | voice, clip, bus, flags, start time (2), offset in the clip in us, gain (F32), rate (F32), low-pass in Hz (F32, 0 for none), send to the reverb (F32, 0 to 1), near (F32), far (F32), doppler (F32), priority (low 16 bits) and limit (high 16 bits), x, y, z (F32), fade-in in ms |
## | (2 + 6 n) 2 place | n, then for each voice: voice, x, y, z, gain, rate (F32) |
## | 0x0005_0003 stop | voice, time (2), fade-out in ms |
## | 0x0006_0004 bus | bus, gain (F32), low-pass in Hz (F32, 0 for none), paused (0 or 1), ramp in ms |
## | 0x000A_0005 ear | position x, y, z, right x, y, z, forward x, y, z (F32) |
## | 0x0004_0006 stop all | fade-out in ms, first voice, last voice |
##
## The caller picks the number of a voice, from 1 to 0x7FFFFFFF. A play of a voice that sounds
## replaces it. With voice 0 the mixer picks a free number from 0x80000000 up. Flags of a play: 1
## loop, 2 no position. Without a position `x` is the pan, -1 left to 1 right, and near, far and
## doppler are not read. A sound has its full gain up to `near` from the ear, and none past `far`.
## Priority is 0 to 255, higher is more important. Limit is the most voices of the clip that
## sound at once, 0 for no limit.
##
## ## Buses
##
## The `body` of `open!` has the same form, and `[]` gives bus 0 only. Bus 0 is the master. The
## buses have their numbers in the order of their records, and the effects follow their bus.
##
## | Header | Words after it |
## | --- | --- |
## | 0x0008_0010 bus | number of the bus that it feeds (not read for bus 0), gain (F32), when the page is hidden (0 pause, 1 play on), duck: number of the bus that lowers this one (0xFFFFFFFF for none), dB (F32), attack in ms (F32), release in ms (F32) |
## | 0x0002_0011 low-pass | Hz (F32) |
## | 0x0002_0012 high-pass | Hz (F32) |
## | 0x0005_0013 compress | threshold in dB (F32), ratio (F32), attack in ms (F32), release in ms (F32) |
## | 0x0003_0014 reverb | seconds (F32), damping (F32, 0 to 1) |
Audio(s) :: { io : Io(s), port : U32 }.{

	## A sound in the host. `ns` is its length.
	Clip := { id : U32, ns : U64, channels : U32 }

	## `Decode` keeps the samples in memory. `Stream` decodes while the clip plays, for music.
	## `Auto` streams a clip longer than 10 s.
	Mode : [Auto, Decode, Stream]

	## The mixer of the app, with the buses of the layout above. It does not wait for the first
	## press of the player that a browser needs (`Frame.Input.audio.status` is then `Locked`).
	open! : Io(s), List(U8) => Try(Audio(s), Asset.Error)
	open! = |io, buses| {
		# The text is the mark that `boink build` (zig/boink/src/site.zig) finds in the wasm: then
		# the site gets audio.js.
		a = io.op!(153, 0, "boink:core.Audio.open!.media", buses)
		if (a.status == 200) Ok({ io, port: a.num.to_u32_wrap() }) else Err(Asset.error_of(a))
	}

	## A clip from an Ogg Vorbis, MP3 or WAV file, or from an Opus sound of an asset pack. The clip keeps its own bytes, so the file can
	## be closed after it.
	load! : Audio(s), Asset.Slice, Audio.Mode => Try(Audio.Clip, Asset.Error)
	load! = |au, s, mode| clip_of(au.io.op!(154, s.file.id, load_text(s, mode), []))

	## Free the clip. A voice that plays it fades out first.
	free! : Audio(s), Audio.Clip => {}
	free! = |au, c| {
		_ = au.io.op!(155, c.id.to_u64(), "", [])
		{}
	}

	## Commands of the layout above, from a task or a handler.
	send! : Audio(s), List(U8) => {}
	send! = |au, commands| {
		_ = au.io.op!(156, au.port.to_u64(), "", commands)
		{}
	}

	## Play the clip once, now. Defaults: `bus` 0, `gain` 1, `pan` 0 (-1 left, 1 right), `rate` 1.
	play! : Audio(s), Audio.Clip, { bus ?: U32, gain ?: F32, pan ?: F32, rate ?: F32 } => {}
	play! = |au, c, o| au.send!(play_bytes(c, { bus: o.?bus ?? 0, gain: o.?gain ?? 1, pan: o.?pan ?? 0, rate: o.?rate ?? 1 }))

	## The port for `Encoder.post` from a frame loop.
	port : Audio(s) -> U32
	port = |au| au.port
}

load_text : Asset.Slice, Audio.Mode -> Str
load_text = |s, mode| {
	m =
		match mode {
			Auto => "0"
			Decode => "1"
			Stream => "2"
		}
	"${Asset.text(s)}\t${m}"
}

clip_of : Io.Answer -> Try(Audio.Clip, Asset.Error)
clip_of = |a|
	if a.status == 200 {
		fields = a.text.split_on("\t")
		Ok({ id: a.num.to_u32_wrap(), ns: U64.from_str(fields.first() ?? "") ?? 0, channels: U32.from_str(fields.get(1) ?? "") ?? 0 })
	} else {
		Err(Asset.error_of(a))
	}

# One play with no position, of a voice that the mixer picks, at priority 128.
play_bytes : Audio.Clip, { bus : U32, gain : F32, pan : F32, rate : F32 } -> List(U8)
play_bytes = |c, o|
	[1, 0x0014_0001, 0, c.id, o.bus, 2, 0, 0, 0, o.gain.to_bits(), o.rate.to_bits(), 0, 0, 0, 0, 0, 128, o.pan.to_bits(), 0, 0, 0].fold([], |b, w| w.to_u64().append_le_bytes_to(b, 4) ?? [])

# ------------------------------------------------------------ tests

slice : Asset.Slice
slice = Asset.whole({ id: 4, len: 90 })

expect [Auto, Decode, Stream].map(|mode| load_text(slice, mode)) == ["0 90 90 raw\t0", "0 90 90 raw\t1", "0 90 90 raw\t2"]

expect clip_of({ status: 200, num: 5, text: "1500000000\t2", body: [] }).map_ok(|c| (c.id, c.ns, c.channels)) == Ok((5, 1500000000, 2))

expect clip_of({ status: 9, num: 0, text: "not a sound", body: [] }).map_ok(|c| c.id) == Err(Invalid("not a sound"))

expect {
	b = play_bytes({ id: 5, ns: 0, channels: 1 }, { bus: 3, gain: 0.5, pan: -1, rate: 2 })
	word = |i| U32.from_le_bytes(b, 4 * i) ?? 99
	# The contract, then a header whose length is that of the whole record.
	b.len() == 4 * 21 and word(0) == 1 and word(1) == 0x0014_0001 and [2, 3, 4, 5, 9, 10, 16, 17].map(word) == [0, 5, 3, 2, 0x3F000000, 0x40000000, 128, 0xBF800000]
}
