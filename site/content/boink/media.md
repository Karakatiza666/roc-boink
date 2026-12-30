---
description: "Use the microphone, the camera and sounds with core.Media."
---

`core.Media` captures the microphone and the camera, records, takes photos and plays sounds. It is the same on every platform that has media.

## Capture and record

A stream belongs to the task that opened it. When the task ends, the stream stops and the camera light goes off.

```roc
import core.Io
import core.Media

record! : Io(Model) => Try({}, [Canceled, Denied, NoDevice, NotHere(Str), Failed(Str)])
record! = |io| {
	stream = Media.open!(io, Media.camera)?
	recording = Media.record!(io, stream, "")?
	io.when!(|m| if (!m.recording) Ok({}) else Err(Wait))?
	clip = Media.finish!(io, recording)?
	url = Io.file_url!(io, clip.file) ?? ""
	io.write!(|m| { ..m, clip: url })
	Ok({})
}
```

`stream.url` is `boink-media:ID`. Give it to `src` of a `<video>` or `<audio>` to show a preview.

## Calls

| Call | Result |
|---|---|
| `Media.open!(io, request)` | A `Media.Capture` with `id`, `url`, `width`, `height` |
| `Media.close!(io, stream)` | Stops the stream |
| `Media.level!(io, stream)` | The loudness, 0 to 1, about 20 times a second |
| `Media.record!(io, stream, mime)` | A `Media.Recording`. `mime` is a hint or `""` |
| `Media.finish!(io, recording)` | A `Media.Clip`: a picked file |
| `Media.photo!(io, stream)` | A `Media.Clip` with a JPEG picture |
| `Media.waveform!(io, file, count)` | `count` peaks, 0 to 255, of an audio file |
| `Media.play_sound!(io, url)` | Plays the sound and waits for its end |
| `Media.permission!(io, Microphone)` | `Granted`, `Denied`, `Ask` or `Unknown` |
| `Media.devices!(io)` | The microphones, cameras and speakers |

`Media.microphone` asks for the default microphone. `Media.camera` asks for the front camera and the microphone. A request is a record: `{ audio : Bool, camera : [None, Front, Back, Any], device : Str }`.

A `Clip` has a `file` id. `Io.read_file!`, `Io.file_url!`, `Io.digest_file!`, `Io.save_copy!` and `Http.file_body` take it. `Io.release_file!` frees it.

## Problems

| Problem | Meaning |
|---|---|
| `Denied` | The user refused |
| `NoDevice` | No such device, or the stream or recording is gone |
| `NotHere(why)` | This host or page cannot do it |
| `Canceled` | The task was canceled |
| `Failed(why)` | Another failure |

## Platforms

| Feature | Web | Blitz | DVUI | MacOS | Android | iOS |
|---|---|---|---|---|---|---|
| `Media` calls | Yes | No | No | No | No | No |

A platform with "No" answers `NotHere` with the reason. `Io.restrict` without `desktop` answers `NotHere` for every call but `permission!` (always allowed) and `waveform!` (needs `files`).
