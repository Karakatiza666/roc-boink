---
description: "Use the microphone, the camera, sounds and audio and video playback with core.Media."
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

## Play audio and video

`<audio>` and `<video>` take binds for playback. The model controls the element, and the element writes the model back.

```boink Player.boink
<script lang="roc">
Model : { paused : Bool, time : F64, duration : F64, volume : F64 }

init! = |_args, _ctx| { paused: True, time: 0, duration: 0, volume: 1 }
</script>

<main>
	<video src="/intro.mp4" bind:paused={paused} bind:time={time} bind:volume={volume}
		onloadedmetadata={|i| duration = i.duration}></video>
	<button onclick={|_| paused = !paused}>{if paused "Play" else "Pause"}</button>
	<input type="range" min="0" max={duration.to_str()} step="0.1" bind:value={time} />
	<button onclick={|_| time = 0}>Start again</button>
</main>
```

| Form | Type | Meaning |
|---|---|---|
| `src={url}` | `Str` | An http(s) URL, a `file_url!` URL, or `stream.url` of `Media.open!` |
| `bind:paused={p}` | `Bool` | Play when false, pause when true. The element writes it on play, pause and end. A play that the browser refuses writes `True` |
| `bind:time={t}` | `F64` | The position in seconds. A change of more than 0.5 s seeks. The element writes it about 4 times a second while it plays, and after a seek |
| `bind:volume={v}` | `F64` | 0 to 1 |
| `bind:muted={m}` | `Bool` | The sound is off |
| `bind:rate={r}` | `F64` | The speed. 1 is normal |
| `onloadedmetadata={\|i\| ...}` | `Media.Info` | `duration` in seconds, `width` and `height` in px (0 for audio) |
| `onended={\|_\| ...}` | `Str` | The end |

A bind of a field of another type is an error, for example `bind:time` of a `Str`. Blitz draws no audio and no video, so it refuses these binds.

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

## On the web

| Part | How |
|---|---|
| Capture | `getUserMedia`. The page must be https or localhost, else `NotHere` |
| Level | An `AnalyserNode` of the capture |
| Recording | `MediaRecorder`, a file named `recording.webm` (or the extension of its type) |
| Photo | A frame of the camera, drawn on a canvas |
| Waveform | `decodeAudioData` of the file |
| Preview | A `boink-media:` URL in `src` sets the element's `srcObject`. The attribute stays |

The browser asks the user before the first capture. The code is in the add-on `media.js`. A site gets it only when the app uses `core.Media`.

## Problems

| Problem | Meaning |
|---|---|
| `Denied` | The user refused |
| `NoDevice` | No such device, or the stream or recording is gone |
| `NotHere(why)` | This host or page cannot do it |
| `Canceled` | The task was canceled |
| `Failed(why)` | Another failure |

## On macOS

| Part | How |
|---|---|
| Capture | An `AVCaptureSession` with the microphone and, when asked, a camera. The device id of a request with a camera names the camera |
| Level | The average power of the capture's audio channel, as a value from 0 to 1. A `surface` can draw it live as the source [`audio.level`](/docs/macos/templates#surface-sources) |
| Recording | `AVCaptureAudioFileOutput` for audio (`audio/mp4` (`.m4a`) by default, also `audio/wav` and `audio/aiff`), `AVCaptureMovieFileOutput` for a camera (`video/quicktime`, `.mov`). Another hint answers `NotHere`. The file goes to the app's caches, `Library/Caches/<app>/boink-files` |
| Photo | `AVCapturePhotoOutput`, a JPEG file in the same folder |
| Waveform | `AVAudioFile` of the picked file, on a thread of its own |
| Sound | `AVPlayer` of a `file_url!` URL or an http(s) URL |
| Permission | macOS asks the user before the first capture. The app's `Info.plist` must have `NSMicrophoneUsageDescription` (and `NSCameraUsageDescription` for a camera), else `open!` answers `NotHere` with the key. `boink bundle` writes them from [`MacBundle.microphone_usage` and `camera_usage`](/docs/macos/bundle#usage-texts) of `Build.roc`. A sandboxed app needs `MacBundle.Entitlement` `Microphone` and `Camera` |
| Devices | The microphones and cameras. macOS gives no speakers |

macOS has no `<audio>` and no `<video>` element yet, so there is no preview of a capture and boink refuses the binds of section "Play audio and video".

In a spec, the test host captures nothing. The engine records each request for `expect-host`: `media open audio` (and ` camera front`, ` device ID`), `media record 1 audio/mp4`, `media finish 1`, `media close 1`, `media drop 1` (the scope ended before `finish!`), `media photo 1`, `media waveform NAME 4`, `media play URL`, `media permission microphone`, `media devices`. A level comes 50 ms later on the test clock: 0.2, 0.4, 0.6, 0.8, then again. The surface source `audio.level` is 0.5 while an audio capture is open, else 0. A recording is a picked file `recording.m4a` in memory. `host-answer "media-permission" "denied"` refuses the next `open!`, and the permission stays denied. `host-answer "media-play" "" :hold` plays a sound until a cancel (`media stop URL`). Example: `examples/macos/voice_memo`.

## Where it works

| Feature | Web | Blitz | DVUI | MacOS | Android | iOS |
|---|---|---|---|---|---|---|
| `Media` calls | Yes | No | No | Yes, but no preview | No | No |
| `<audio>` and `<video>` binds | Yes | No | No | No | No | No |

A platform with "No" answers `NotHere` with the reason. `Io.restrict` without `desktop` answers `NotHere` for every call but `permission!` (always allowed) and `waveform!` (needs `files`).
