// The microphone, the camera and sounds of core `Media` (design 0010 mac-services 3.13, `Io`
// kinds 160 to 169; `boink_host_media` of boink_engine.h) on AVFoundation.
//
// A capture is an AVCaptureSession with the microphone and, when asked, a camera. Its
// AVCaptureAudioDataOutput feeds the meter: a level is the average power of the output's audio
// channel, as an amplitude from 0 to 1. A recording is an AVCaptureAudioFileOutput (audio only)
// or an AVCaptureMovieFileOutput (with a camera) into the file that the engine names; a photo
// comes from an AVCapturePhotoOutput. A waveform reads the file with AVAudioFile on a queue of
// its own. A sound is an AVPlayer.
//
// The engine calls this on the main thread, on the main stack. A request that waits answers 0
// and later `boink_engine_media_done`, on the main thread, a turn of its own. A session starts
// and stops on a queue of its own (`startRunning` blocks). A test build's engine answers from
// its stub and never calls this.

import AVFoundation
import AppKit
import BoinkEngine
import CoreMedia

/// The requests of the engine that are no kind of core `Media` (boink_engine.h).
private let cancelCall: UInt32 = 1
private let dropRecording: UInt32 = 2

/// The bytes of the last answer given at once: the engine reads them before the next call.
private var lastAnswer = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: 0)

private func answerNow(_ status: UInt32, _ bytes: [UInt8], _ out: UnsafeMutablePointer<UnsafePointer<UInt8>?>?,
                       _ outLen: UnsafeMutablePointer<Int>?) -> UInt32 {
    lastAnswer.deallocate()
    lastAnswer = .allocate(capacity: bytes.count)
    _ = lastAnswer.initialize(from: bytes)
    out?.pointee = lastAnswer.baseAddress.map { UnsafePointer($0) }
    outLen?.pointee = bytes.count
    return status
}

/// Perform media request `kind` of call `id` (see boink_engine.h): a status now, or 0 and the
/// answer later.
@_cdecl("boink_host_media")
public func boinkHostMedia(_ id: UInt32, _ kind: UInt32, _ num: UInt64, _ text: UnsafePointer<UInt8>?, _ len: Int,
                           _ out: UnsafeMutablePointer<UnsafePointer<UInt8>?>?, _ outLen: UnsafeMutablePointer<Int>?) -> UInt32 {
    let value = String(decoding: UnsafeBufferPointer(start: text, count: text == nil ? 0 : len), as: UTF8.self)
    let now: (UInt32, String)
    switch kind {
    case cancelCall:
        media.cancel(UInt32(truncatingIfNeeded: num))
        return 200
    case dropRecording:
        media.drop(num)
        return 200
    case 160: now = media.open(id, value)
    case 161: now = media.level(id, num)
    case 162: now = media.record(id, num, value)
    case 163: now = media.finish(id, num)
    case 164:
        media.close(num)
        return 200
    case 165: now = media.photo(id, num, value)
    case 166:
        waveform(id, value, Int(num))
        return 0
    case 167: now = media.play(id, value)
    case 168: now = (200, permissionWord(value))
    case 169: return answerNow(200, Array(deviceLines().utf8), out, outLen)
    default: now = (3, "media: an unknown request")
    }
    return now.0 == 0 ? 0 : answerNow(now.0, Array(now.1.utf8), out, outLen)
}

/// Answer call `id` in a later turn of the main thread (never inside `boink_host_media`, which
/// the engine calls from a task).
private func answerLater(_ id: UInt32, _ status: UInt16, num: UInt64 = 0, _ text: String = "") {
    answerLater(id, status, num: num, bytes: Array(text.utf8))
}

private func answerLater(_ id: UInt32, _ status: UInt16, num: UInt64 = 0, bytes: [UInt8]) {
    DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.host?.mediaDone(id, status, num, bytes) }
}

extension Host {
    /// The later answer of media call `id`: a turn of its own.
    func mediaDone(_ id: UInt32, _ status: UInt16, _ num: UInt64, _ bytes: [UInt8]) {
        if halted { return }
        turn(.event) {
            bytes.withUnsafeBufferPointer { boink_engine_media_done(id, status, num, $0.baseAddress, $0.count) }
            return 1
        }
        drain()
    }
}

// MARK: - Permission and devices

/// The Info.plist key that a use of `type` needs; macOS stops an app that asks without it.
private func usageKey(_ type: AVMediaType) -> String {
    type == .video ? "NSCameraUsageDescription" : "NSMicrophoneUsageDescription"
}

/// Ask the user for each of `types` that is not decided yet; `then` on the main thread with
/// true when every type is allowed.
private func askAccess(_ types: [AVMediaType], _ then: @escaping (Bool) -> Void) {
    guard let type = types.first else { return then(true) }
    let rest = Array(types.dropFirst())
    switch AVCaptureDevice.authorizationStatus(for: type) {
    case .authorized: askAccess(rest, then)
    case .notDetermined:
        AVCaptureDevice.requestAccess(for: type) { granted in
            DispatchQueue.main.async { granted ? askAccess(rest, then) : then(false) }
        }
    default: then(false)
    }
}

/// Kind 168: `granted`, `denied`, `prompt` or `unknown`.
private func permissionWord(_ name: String) -> String {
    let type: AVMediaType
    switch name {
    case "microphone": type = .audio
    case "camera": type = .video
    default: return "unknown"
    }
    switch AVCaptureDevice.authorizationStatus(for: type) {
    case .authorized: return "granted"
    case .notDetermined: return "prompt"
    case .denied, .restricted: return "denied"
    @unknown default: return "unknown"
    }
}

private func allDevices() -> [AVCaptureDevice] {
    AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .builtInWideAngleCamera, .external, .continuityCamera],
                                     mediaType: nil, position: .unspecified).devices
}

/// Kind 169: `KIND\tID\tLABEL` of each microphone and camera. AVFoundation lists no speakers.
private func deviceLines() -> String {
    allDevices().compactMap { d -> String? in
        let kind = d.hasMediaType(.audio) ? "mic" : d.hasMediaType(.video) ? "camera" : nil
        return kind.map { "\($0)\t\(d.uniqueID)\t\(d.localizedName)" }
    }.joined(separator: "\n")
}

/// The device of `type` for a request: the one named `id`, else by the camera word.
private func device(_ type: AVMediaType, id: String, camera: String) -> AVCaptureDevice? {
    if !id.isEmpty {
        guard let d = AVCaptureDevice(uniqueID: id), d.hasMediaType(type) else { return nil }
        return d
    }
    guard type == .video, camera != "any" else { return AVCaptureDevice.default(for: type) }
    let wanted: AVCaptureDevice.Position = camera == "back" ? .back : .front
    if let d = allDevices().first(where: { $0.hasMediaType(.video) && $0.position == wanted }) { return d }
    // A Mac's own camera faces the user, whatever position it gives.
    return camera == "front" ? AVCaptureDevice.default(for: .video) : nil
}

// MARK: - Captures

/// The average power of the meter's audio channel, as an amplitude from 0 to 1.
private func amplitude(_ meter: AVCaptureAudioDataOutput) -> Float {
    let db = meter.connection(with: .audio)?.audioChannels.first?.averagePowerLevel ?? -160
    return min(1, max(0, pow(10, db / 20)))
}

/// The meter's output needs a delegate for its samples to flow; the level is read from the
/// connection's channel.
private final class MeterSink: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {}
}

private final class Capture {
    let session = AVCaptureSession()
    let hasCamera: Bool
    var meter: AVCaptureAudioDataOutput?
    var photos: AVCapturePhotoOutput?
    /// The recording under way, if any.
    var recording: UInt64?

    init(hasCamera: Bool) { self.hasCamera = hasCamera }
}

private final class Recording: NSObject, AVCaptureFileOutputRecordingDelegate {
    let output: AVCaptureFileOutput
    let url: URL
    /// The call of `finish!` that waits for the end of the file.
    var finishCall: UInt32?
    /// The end of the file: nil while it is written, else the answer of `finish!`.
    var ended: (UInt16, String)?
    var dropped = false
    /// The length is the time from the start to the stop, as on the web.
    let started = Date()

    init(output: AVCaptureFileOutput, url: URL) {
        self.output = output
        self.url = url
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL, from connections: [AVCaptureConnection], error: Error?) {
        let ms = Int((Date().timeIntervalSince(started) * 1000).rounded())
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue
        // AVFoundation reports a stop by a closed session as an error, with the file complete.
        let complete = (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool ?? (error == nil)
        let answer: (UInt16, String)
        if complete, let size {
            answer = (200, "\(ms)\t\(size)\t\(url.path)")
        } else {
            answer = (6, error?.localizedDescription ?? "the recording has no file")
        }
        DispatchQueue.main.async { media.ended(self, answer) }
    }
}

/// Writes a photo into its file, then answers its call.
private final class PhotoTaker: NSObject, AVCapturePhotoCaptureDelegate {
    let call: UInt32
    let url: URL

    init(call: UInt32, url: URL) {
        self.call = call
        self.url = url
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let answer: (UInt16, String)
        if let data = photo.fileDataRepresentation(), error == nil {
            do {
                try data.write(to: url)
                answer = (200, "0\t\(data.count)\t\(url.path)")
            } catch {
                answer = (6, error.localizedDescription)
            }
        } else {
            answer = (6, error?.localizedDescription ?? "the camera gave no picture")
        }
        DispatchQueue.main.async {
            media.photosTaken.removeValue(forKey: self.call)
            answerLater(self.call, answer.0, answer.1)
        }
    }
}

/// A sound that plays until its end or a cancel.
private final class Sound {
    let player: AVPlayer
    var observers: [NSObjectProtocol] = []
    var statusWatch: NSKeyValueObservation?

    init(_ url: URL) { player = AVPlayer(url: url) }

    func stop() {
        player.pause()
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        statusWatch = nil
    }
}

/// The captures, recordings, photos and sounds, all on the main thread.
private final class Media {
    var captures: [UInt64: Capture] = [:]
    var recordings: [UInt64: Recording] = [:]
    var photosTaken: [UInt32: PhotoTaker] = [:]
    var sounds: [UInt32: Sound] = [:]
    /// Opens that still ask the user or start their session.
    var opening: Set<UInt32> = []
    let meterSink = MeterSink()
    let meterQueue = DispatchQueue(label: "boink.media.meter")
    let sessionQueue = DispatchQueue(label: "boink.media.session")
    /// Captures and recordings share the ids, which stay below 2^61 (boink_engine.h).
    var nextId: UInt64 = 0

    func gone(_ what: String, _ id: UInt64) -> (UInt32, String) { (4, "\(what) \(id)") }

    /// `CANCEL`: nobody waits for call `call` any more. A sound stops; an open that still asks
    /// or starts closes its session when it is ready.
    func cancel(_ call: UInt32) {
        opening.remove(call)
        if let sound = sounds.removeValue(forKey: call) { sound.stop() }
    }

    /// Kind 160: `AUDIO\tCAMERA\tDEVICE`.
    func open(_ call: UInt32, _ text: String) -> (UInt32, String) {
        let parts = text.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        let audio = parts.first == "1"
        let camera = parts.count > 1 ? parts[1] : "none"
        let id = parts.count > 2 ? parts[2] : ""
        let hasCamera = camera != "none"
        var types: [AVMediaType] = []
        if audio { types.append(.audio) }
        if hasCamera { types.append(.video) }
        if let key = types.map(usageKey).first(where: { Bundle.main.object(forInfoDictionaryKey: $0) == nil }) {
            return (3, "the app's Info.plist has no \(key)")
        }
        opening.insert(call)
        askAccess(types) { granted in
            guard self.opening.contains(call) else { return }
            guard granted else {
                self.opening.remove(call)
                return answerLater(call, 5)
            }
            self.startSession(call, audio: audio, camera: camera, device: id)
        }
        return (0, "")
    }

    private func startSession(_ call: UInt32, audio: Bool, camera: String, device id: String) {
        let hasCamera = camera != "none"
        let c = Capture(hasCamera: hasCamera)
        var size = "0\t0"
        c.session.beginConfiguration()
        do {
            if audio {
                // With a camera, the device id names the camera; the microphone is the default.
                guard let mic = device(.audio, id: hasCamera ? "" : id, camera: camera) else { throw Missing() }
                let input = try AVCaptureDeviceInput(device: mic)
                guard c.session.canAddInput(input) else { throw Missing() }
                c.session.addInput(input)
                let meter = AVCaptureAudioDataOutput()
                meter.setSampleBufferDelegate(meterSink, queue: meterQueue)
                if c.session.canAddOutput(meter) {
                    c.session.addOutput(meter)
                    c.meter = meter
                }
            }
            if hasCamera {
                guard let cam = device(.video, id: id, camera: camera) else { throw Missing() }
                let input = try AVCaptureDeviceInput(device: cam)
                guard c.session.canAddInput(input) else { throw Missing() }
                c.session.addInput(input)
                let photos = AVCapturePhotoOutput()
                if c.session.canAddOutput(photos) {
                    c.session.addOutput(photos)
                    c.photos = photos
                }
                let dims = CMVideoFormatDescriptionGetDimensions(cam.activeFormat.formatDescription)
                size = "\(dims.width)\t\(dims.height)"
            }
        } catch is Missing {
            c.session.commitConfiguration()
            opening.remove(call)
            return answerLater(call, 4)
        } catch {
            c.session.commitConfiguration()
            opening.remove(call)
            return answerLater(call, 6, error.localizedDescription)
        }
        c.session.commitConfiguration()
        let session = c.session
        sessionQueue.async {
            session.startRunning()
            DispatchQueue.main.async {
                // The task was canceled while the session started.
                guard self.opening.remove(call) != nil else {
                    self.sessionQueue.async { session.stopRunning() }
                    return
                }
                self.nextId += 1
                self.captures[self.nextId] = c
                // Again for a later capture: `register` also redraws the surfaces that read it.
                if c.meter != nil { SurfaceSources.shared.register(AudioLevelSource { media.levels() }) }
                answerLater(call, 200, num: self.nextId, size)
            }
        }
    }

    private struct Missing: Error {}

    /// Kind 164, and the end of the capture's scope: its recording ends with it, and its
    /// `finish!` still gives the file.
    func close(_ id: UInt64) {
        guard let c = captures.removeValue(forKey: id) else { return }
        let session = c.session
        sessionQueue.async { session.stopRunning() }
        if c.meter != nil { SurfaceSources.shared.changed("audio.level") }
    }

    /// The level of each open audio capture now.
    func levels() -> [Float] { captures.values.compactMap { $0.meter.map(amplitude) } }

    /// Kind 161: the level about 50 ms later.
    func level(_ call: UInt32, _ id: UInt64) -> (UInt32, String) {
        guard let c = captures[id] else { return gone("capture", id) }
        guard let meter = c.meter else { return (3, "the capture has no audio") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            answerLater(call, 200, String(amplitude(meter)))
        }
        return (0, "")
    }

    /// Kind 162: record capture `id` into the file at `path`; its extension is the type.
    func record(_ call: UInt32, _ id: UInt64, _ path: String) -> (UInt32, String) {
        guard let c = captures[id] else { return gone("capture", id) }
        if let r = c.recording, recordings[r]?.ended == nil { return (6, "a recording of the capture is under way") }
        let url = URL(fileURLWithPath: path)
        let output: AVCaptureFileOutput
        let type: AVFileType?
        if c.hasCamera {
            output = AVCaptureMovieFileOutput()
            type = nil
        } else {
            output = AVCaptureAudioFileOutput()
            type = ["m4a": AVFileType.m4a, "wav": .wav, "aiff": .aiff][url.pathExtension]
            if type == nil { return (3, "the format .\(url.pathExtension) is not here") }
        }
        guard c.session.canAddOutput(output) else { return (6, "the capture cannot record now") }
        c.session.beginConfiguration()
        c.session.addOutput(output)
        c.session.commitConfiguration()
        nextId += 1
        let r = Recording(output: output, url: url)
        recordings[nextId] = r
        c.recording = nextId
        if let audioOut = output as? AVCaptureAudioFileOutput, let type {
            audioOut.startRecording(to: url, outputFileType: type, recordingDelegate: r)
        } else {
            output.startRecording(to: url, recordingDelegate: r)
        }
        // The id goes in `num`, which only a later answer has.
        answerLater(call, 200, num: nextId)
        return (0, "")
    }

    /// Kind 163: stop the recording; the answer comes when the file is complete.
    func finish(_ call: UInt32, _ id: UInt64) -> (UInt32, String) {
        guard let r = recordings[id] else { return gone("recording", id) }
        if let ended = r.ended {
            recordings[id] = nil
            answerLater(call, ended.0, ended.1)
            return (0, "")
        }
        r.finishCall = call
        r.output.stopRecording()
        return (0, "")
    }

    /// `DROP`: the recording's scope ended before `finish!`; its file goes.
    func drop(_ id: UInt64) {
        guard let r = recordings[id] else { return }
        r.dropped = true
        if let answer = r.ended {
            ended(r, answer)
        } else {
            r.output.stopRecording()
        }
    }

    /// The file of `r` is complete (or failed).
    func ended(_ r: Recording, _ answer: (UInt16, String)) {
        guard let id = recordings.first(where: { $0.value === r })?.key else { return }
        for c in captures.values where c.recording == id {
            c.session.beginConfiguration()
            c.session.removeOutput(r.output)
            c.session.commitConfiguration()
            c.recording = nil
        }
        if r.dropped {
            recordings[id] = nil
            try? FileManager.default.removeItem(at: r.url)
            return
        }
        if let call = r.finishCall {
            recordings[id] = nil
            answerLater(call, answer.0, answer.1)
        } else {
            // A closed capture stopped it: `finish!` takes the file later.
            r.ended = answer
        }
    }

    /// Kind 165: a JPEG of the camera into the file at `path`.
    func photo(_ call: UInt32, _ id: UInt64, _ path: String) -> (UInt32, String) {
        guard let c = captures[id] else { return gone("capture", id) }
        guard let photos = c.photos else { return (3, "the capture has no camera") }
        let taker = PhotoTaker(call: call, url: URL(fileURLWithPath: path))
        photosTaken[call] = taker
        photos.capturePhoto(with: AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg]), delegate: taker)
        return (0, "")
    }

    /// Kind 167: a `file://` URL of a handle (its path as it is) or an http(s) URL.
    func play(_ call: UInt32, _ text: String) -> (UInt32, String) {
        let url: URL
        if text.hasPrefix("file://") {
            url = URL(fileURLWithPath: String(text.dropFirst("file://".count)))
        } else if let u = URL(string: text), u.scheme == "http" || u.scheme == "https" {
            url = u
        } else {
            return (6, "not a URL of a sound: \(text)")
        }
        let sound = Sound(url)
        sounds[call] = sound
        let center = NotificationCenter.default
        let item = sound.player.currentItem
        let end = { (status: UInt16, reason: String) in
            guard self.sounds.removeValue(forKey: call) != nil else { return }
            sound.stop()
            answerLater(call, status, reason)
        }
        sound.observers.append(center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { _ in
            end(200, "")
        })
        sound.observers.append(center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { note in
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError
            end(6, error?.localizedDescription ?? "the sound did not play")
        })
        // A URL that does not load fails the item, not the play.
        sound.statusWatch = item?.observe(\.status) { item, _ in
            guard item.status == .failed else { return }
            let reason = item.error?.localizedDescription ?? "the sound did not play"
            DispatchQueue.main.async { end(6, reason) }
        }
        sound.player.play()
        return (0, "")
    }
}

private let media = Media()

// MARK: - Waveforms

/// Kind 166: the peak (0 to 255) of each of `buckets` equal parts of the audio file at `path`,
/// read on a queue of its own.
private func waveform(_ call: UInt32, _ path: String, _ buckets: Int) {
    DispatchQueue.global(qos: .userInitiated).async {
        let answer: (UInt16, [UInt8])
        do {
            answer = (200, try peaks(URL(fileURLWithPath: path), buckets))
        } catch {
            answer = (6, Array("not audio: \(error.localizedDescription)".utf8))
        }
        answerLater(call, answer.0, bytes: answer.1)
    }
}

private func peaks(_ url: URL, _ buckets: Int) throws -> [UInt8] {
    let file = try AVAudioFile(forReading: url)
    let format = file.processingFormat
    let frames = Int(file.length)
    var peaks = [Float](repeating: 0, count: buckets)
    guard buckets > 0, frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65536) else {
        return [UInt8](repeating: 0, count: buckets)
    }
    var at = 0
    while at < frames {
        try file.read(into: buffer)
        let n = Int(buffer.frameLength)
        if n == 0 { break }
        guard let channels = buffer.floatChannelData else { throw NotFloat() }
        for k in 0..<Int(format.channelCount) {
            let samples = channels[k]
            for i in 0..<n {
                let b = min(buckets - 1, (at + i) * buckets / frames)
                peaks[b] = max(peaks[b], abs(samples[i]))
            }
        }
        at += n
    }
    return peaks.map { UInt8((min(1, $0) * 255).rounded()) }
}

private struct NotFloat: LocalizedError {
    var errorDescription: String? { "the samples are not floating point" }
}
