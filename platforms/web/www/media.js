// media.js: the web host of core `Media` (web-apis 3.3, 3.4): the microphone and the camera, kinds
// 160 to 179 of docs/gpu/DESIGN.md 5.3, and the playback binds of `<audio>` and `<video>`. An add-on:
// runtime.js calls the page's importer, `await options.addons.media()`, at the first media kind or
// media hole, then `media(files, prefix, root, module, signal, addon, streams, fx, warn, handle)`: `files` the
// picked files by id (`files.next` the next id), `signal` the end of the app instance, `handle` the
// runtime's event dispatch. It returns the handler: `(k, num, text, body, task, ac)` gives [status,
// text, body, num] or a promise of it, never a rejection; `ac` is the AbortController of the task's
// wait, which a cancel aborts. Two more calls come from the runtime's ops:
//
//   ('set', element, name, text)  a media hole: `paused`, `muted` ("1" or ""), `time`, `volume`, `rate`
//   ('src', element, url)         the `src` of an element is about to change: a `boink-media:ID` URL
//                                 shows the capture ID (`srcObject`), any other URL drops it
//
//   160 open: `text` "AUDIO\tCAMERA\tDEVICE". 200, `num` the capture id and `text` "WIDTH\tHEIGHT";
//       5 denied, 4 no device, 3 no media in this page, 6 failed. The task's current scope owns it.
//   161 the next level of the audio of capture `num`, about 50 ms later: 200 and the RMS, 0 to 1.
//   162 record capture `num`, `text` a MIME hint: 200 and the recording id; 3 no such format.
//   163 finish recording `num`: 200, `num` a picked-file id, `text` "MIME\tMS\tSIZE".
//   164 close capture `num`: 200.
//   165 a photo of capture `num` (`text` its MIME): 200 as 163, MS 0; 3 for audio only.
//   166 the peaks of the picked audio file `num` in `text` buckets: 200, one byte for each; 6 no audio.
//   167 play the sound at the URL `text` until its end: 200; 6 failed. A cancel stops it.
//   168 the permission of `text` (microphone, camera): 200 granted, denied, prompt or unknown.
//   169 the devices: 200, `body` lines "KIND\tID\tLABEL" (mic, camera, speaker).
//   An unknown capture or recording, or an unknown file for 166, is 4. 170 to 179 are kept: 3.
//
// The element writes a bound value back (`handle`, the event of the bind's name) on play, pause and
// end (`paused`), at each `timeupdate` and seek (`time`), and at a change of the volume (`volume`,
// `muted`) or the speed (`rate`). A play that the browser refuses writes `paused` true.
export function media(files, _prefix, _root, _module, signal, _addon, _streams, _fx, _warn, handle) {
  // Captures by id: { stream, audio (an AudioContext and its analyser, at the first level) }.
  const captures = new Map();
  // Recordings by id: { recorder, chunks, start, stopped (a promise of the recorder's stop) }.
  const recordings = new Map();
  let nextCapture = 1;
  let nextRecording = 1;

  const message = (e) => (e instanceof Error ? e.message : String(e));
  const sleep = (ms, ac) => new Promise((done) => (setTimeout(done, ms), ac.signal.addEventListener('abort', done, { once: true })));

  // ---- capture ----

  async function open(text, task, ac) {
    const [audio, camera, device] = text.split('\t');
    const id = device ? { deviceId: { exact: device } } : {};
    const facing = { front: 'user', back: 'environment' }[camera];
    const want = {
      // The device is the camera's, or the microphone's for audio only.
      audio: audio === '1' && (camera === 'none' && device ? id : true),
      video: camera !== 'none' && { ...(facing && { facingMode: facing }), ...id },
    };
    if (!navigator.mediaDevices?.getUserMedia) return [3, 'the camera and the microphone need https or localhost'];
    let stream;
    try {
      stream = await navigator.mediaDevices.getUserMedia(want);
    } catch (e) {
      const name = e?.name;
      if (name === 'NotAllowedError' || name === 'SecurityError') return [5];
      if (name === 'NotFoundError' || name === 'OverconstrainedError') return [4];
      return [6, message(e)];
    }
    if (ac.signal.aborted) {
      for (const t of stream.getTracks()) t.stop();
      return [2];
    }
    const n = nextCapture++;
    captures.set(n, { stream });
    task?.scopes.at(-1)?.conns.push(() => close(n));
    const video = stream.getVideoTracks()[0]?.getSettings();
    return [200, `${video?.width ?? 0}\t${video?.height ?? 0}`, undefined, n];
  }

  function close(n) {
    const c = captures.get(n);
    if (!c) return false;
    captures.delete(n);
    for (const t of c.stream.getTracks()) t.stop();
    c.audio?.context.close();
    return true;
  }

  async function level(c, ac) {
    if (!c.stream.getAudioTracks().length) return [3, 'the capture has no audio'];
    if (!c.audio) {
      const context = new AudioContext();
      const analyser = context.createAnalyser();
      analyser.fftSize = 1024;
      context.createMediaStreamSource(c.stream).connect(analyser);
      c.audio = { context, analyser, samples: new Float32Array(analyser.fftSize) };
    }
    const { context, analyser, samples } = c.audio;
    if (context.state === 'suspended') context.resume();
    await sleep(50, ac);
    analyser.getFloatTimeDomainData(samples);
    let sum = 0;
    for (const s of samples) sum += s * s;
    return [200, String(Math.min(1, Math.sqrt(sum / samples.length)))];
  }

  // ---- recordings and photos: picked files ----

  // A picked file of `blob`, and the answer of 163 and 165.
  function clip(blob, name, ms) {
    const id = files.next++;
    const type = blob.type;
    files.set(id, new File([blob], `${name}.${/\/(\w+)/.exec(type)?.[1] ?? 'bin'}`, { type }));
    return [200, `${type}\t${Math.round(ms)}\t${blob.size}`, undefined, id];
  }

  function record(c, mime, task) {
    if (mime && !MediaRecorder.isTypeSupported(mime)) return [3, `the format ${mime} is not here`];
    let recorder;
    try {
      recorder = new MediaRecorder(c.stream, mime ? { mimeType: mime } : undefined);
      recorder.start();
    } catch (e) {
      return [6, message(e)];
    }
    const r = { recorder, chunks: [], start: performance.now() };
    recorder.ondataavailable = (e) => e.data.size && r.chunks.push(e.data);
    r.stopped = new Promise((done) => (recorder.onstop = done));
    const n = nextRecording++;
    recordings.set(n, r);
    task?.scopes.at(-1)?.conns.push(() => drop(n));
    return [200, '', undefined, n];
  }

  function drop(n) {
    const r = recordings.get(n);
    recordings.delete(n);
    if (r?.recorder.state !== 'inactive') r?.recorder.stop();
  }

  async function finish(n) {
    const r = recordings.get(n);
    if (!r) return [4, `recording ${n}`];
    recordings.delete(n);
    const ms = performance.now() - r.start;
    // A recorder stops by itself when its capture closes.
    if (r.recorder.state !== 'inactive') r.recorder.stop();
    await r.stopped;
    return clip(new Blob(r.chunks, { type: r.recorder.mimeType }), 'recording', ms);
  }

  // A frame of the camera, drawn on a canvas.
  async function photo(c, mime) {
    if (!c.stream.getVideoTracks().length) return [3, 'the capture has no camera'];
    const v = document.createElement('video');
    v.muted = true;
    v.srcObject = c.stream;
    try {
      await v.play();
      const canvas = document.createElement('canvas');
      canvas.width = v.videoWidth;
      canvas.height = v.videoHeight;
      canvas.getContext('2d').drawImage(v, 0, 0);
      const blob = await new Promise((done) => canvas.toBlob(done, mime || 'image/jpeg'));
      return blob ? clip(blob, 'photo', 0) : [6, 'no picture'];
    } catch (e) {
      return [6, message(e)];
    } finally {
      v.srcObject = null;
    }
  }

  // ---- audio files and sounds ----

  async function waveform(file, buckets) {
    let sound;
    try {
      sound = await new OfflineAudioContext(1, 1, 44100).decodeAudioData(await file.arrayBuffer());
    } catch (e) {
      return [6, `not audio: ${message(e)}`];
    }
    const peaks = new Uint8Array(Math.max(0, Math.min(buckets, 65536)));
    const channels = Array.from({ length: sound.numberOfChannels }, (_, k) => sound.getChannelData(k));
    const size = sound.length / peaks.length;
    for (let b = 0; b < peaks.length; b++) {
      let peak = 0;
      for (const data of channels) for (let i = Math.floor(b * size); i < Math.floor((b + 1) * size); i++) peak = Math.max(peak, Math.abs(data[i]));
      peaks[b] = Math.round(Math.min(1, peak) * 255);
    }
    return [200, '', peaks];
  }

  async function sound(url, ac) {
    const a = new Audio(url);
    ac.signal.addEventListener('abort', () => a.pause(), { once: true });
    try {
      await a.play();
      await new Promise((done, fail) => ((a.onended = done), (a.onerror = () => fail(new Error(a.error?.message || 'the sound did not play')))));
      return [200];
    } catch (e) {
      return [6, message(e)];
    }
  }

  async function permission(name) {
    try {
      return [200, (await navigator.permissions.query({ name })).state];
    } catch {
      return [200, 'unknown'];
    }
  }

  async function devices() {
    if (!navigator.mediaDevices?.enumerateDevices) return [3, 'the camera and the microphone need https or localhost'];
    const kinds = { audioinput: 'mic', videoinput: 'camera', audiooutput: 'speaker' };
    const lines = (await navigator.mediaDevices.enumerateDevices()).filter((d) => kinds[d.kind]).map((d) => `${kinds[d.kind]}\t${d.deviceId}\t${d.label}`);
    return [200, '', new TextEncoder().encode(lines.join('\n'))];
  }

  // ---- the elements ----

  // The binds of an element (the names of its media holes), from its first media hole.
  const BINDS = Symbol('boink media binds');
  const WRITES = { play: ['paused'], pause: ['paused'], ended: ['paused'], timeupdate: ['time'], seeked: ['time'], volumechange: ['volume', 'muted'], ratechange: ['rate'] };
  const valueOf = (n, name) => String(name === 'time' ? n.currentTime : name === 'rate' ? n.playbackRate : n[name]);
  const write = (n, name) => n.isConnected && n[BINDS].has(name) && handle(null, name, n, [n], false, valueOf(n, name));

  function bind(n) {
    n[BINDS] = new Set();
    for (const [type, names] of Object.entries(WRITES)) n.addEventListener(type, () => names.forEach((name) => write(n, name)), { signal });
  }

  function set(n, name, text) {
    if (!n[BINDS]) bind(n);
    n[BINDS].add(name);
    const on = text !== '';
    const number = Number(text);
    if (name === 'paused') {
      if (on === n.paused) return;
      if (on) n.pause();
      // A refused play (no user gesture) leaves the element paused: the model gets that back.
      else n.play().catch(() => write(n, 'paused'));
    } else if (name === 'muted') n.muted = on;
    else if (name === 'time') {
      if (Math.abs(n.currentTime - number) > 0.5) n.currentTime = number;
    } else if (name === 'volume') n.volume = Math.min(1, Math.max(0, number));
    else if (name === 'rate') n.playbackRate = number;
  }

  function src(n, url) {
    if (!('srcObject' in n)) return;
    const c = url.startsWith('boink-media:') && captures.get(Number(url.slice(12)));
    if (c || n.srcObject) n.srcObject = c ? c.stream : null;
  }

  signal.addEventListener('abort', () => {
    for (const n of [...recordings.keys()]) drop(n);
    for (const n of [...captures.keys()]) close(n);
  });

  return (k, num, text, body, task, ac) => {
    if (k === 'set') return set(num, text, body);
    if (k === 'src') return src(num, text);
    const c = captures.get(num);
    const gone = [4, `capture ${num}`];
    if (k === 160) return open(text, task, ac);
    if (k === 161) return c ? level(c, ac) : gone;
    if (k === 162) return c ? record(c, text, task) : gone;
    if (k === 163) return finish(num);
    if (k === 164) return close(num) ? [200] : gone;
    if (k === 165) return c ? photo(c, text) : gone;
    if (k === 166) return files.has(num) ? waveform(files.get(num), Number(text)) : [4, `file ${num}`];
    if (k === 167) return sound(text, ac);
    if (k === 168) return permission(text);
    if (k === 169) return devices();
    return [3, `not on the web: kind ${k}`];
  };
}
