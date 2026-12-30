// The parts of this host for the files, sounds, saves, text, gamepads and GPU of an app (`boink_engine_host` of boink_engine.h), the
// audio session, and the life of the app for them. The Kotlin twins are Devices.kt and MainActivity.kt.
import AVFAudio
import UIKit

@MainActor enum GameParts {
    /// The files of the app (`ios.sh link --assets`).
    private static var assets: String? {
        let folder = Bundle.main.bundlePath + "/assets"
        return FileManager.default.fileExists(atPath: folder) ? folder : nil
    }

    /// `Library/Application Support/<app>/saves`, which the backups of the user have. The engine makes it at the first write.
    private static var saves: String? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "boink").appendingPathComponent("saves").path
    }

    /// Before the start of the engine.
    static func give() {
        var parts = boink_host_parts()
        parts.flags = UInt32(BOINK_HOST_PADS)
        parts.media_api = boink_host_media_api
        parts.gpu_api = boink_host_gpu_api
        parts.audio_open = { MainActor.assumeIsolated { Sound.shared.open() } }
        parts.rumble = { pad, device, low, high, ms in
            MainActor.assumeIsolated { LiveHost.shared.devices.rumble(pad, device, low: low, high: high, ms: ms) }
        }
        parts.focus = { action in
            // The engine can be inside a turn.
            DispatchQueue.main.async { MainActor.assumeIsolated { LiveHost.shared.devices.moveFocus(action) } }
        }
        let text = TextEngine.table
        Bytes.with(assets ?? "") { a, assetsLen in
            Bytes.with(saves ?? "") { s, savesLen in
                withUnsafePointer(to: text) { t in
                    if assetsLen > 0 { (parts.assets, parts.assets_len) = (a, assetsLen) }
                    if savesLen > 0 { (parts.saves, parts.saves_len) = (s, savesLen) }
                    parts.text = t
                    boink_engine_host(&parts)
                }
            }
        }
    }
}

/// The audio session. The engine opens the sound at the first sound of the app. Until then the session stays as it is, so the music of
/// another app goes on.
@MainActor final class Sound {
    static let shared = Sound()
    private var opened = false
    /// The engine knows that the app has the sound.
    private var has = false
    /// The fade of a hidden app (hostlib/media/audio.zig `fade_ms`, 100) and the stop of its device.
    private static let fadeMs = 300

    /// `boink_host_parts.audio_open`.
    func open() {
        guard !opened else { return }
        opened = true
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            MainActor.assumeIsolated { Sound.shared.interrupted(type == AVAudioSession.InterruptionType.began.rawValue) }
        }
        // The system started its audio service again: each audio object is dead.
        center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: .main) { _ in
            MainActor.assumeIsolated {
                logLine("[host] audio: the service of the system started again")
                _ = boink_engine_app(UInt32(BOINK_APP_AUDIO_DEVICE), 0)
                Sound.shared.ask()
            }
        }
        ask()
    }

    private func interrupted(_ began: Bool) {
        if began { set(false) } else { ask() }
    }

    /// Asks the system for the sound. A phone call refuses it. Then the next activation of the app asks again.
    func ask() {
        guard opened else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            // The sound of a game: the mute switch and the lock stop it, and other apps are silent.
            try session.setCategory(.soloAmbient)
            try session.setActive(true)
            set(true)
        } catch {
            logLine("[host] audio: no sound now: \(error.localizedDescription)")
            set(false)
        }
    }

    /// The app is hidden: another app may play again. The sounds fade out first, because a session with a running sound does not end.
    func release() {
        guard opened else { return }
        let app = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        let end = {
            app.endBackgroundTask(task)
            task = .invalid
        }
        task = app.beginBackgroundTask(expirationHandler: end)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(Sound.fadeMs)) {
            MainActor.assumeIsolated {
                if app.applicationState == .background {
                    self.has = false
                    do {
                        try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                        logLine("[host] audio: other apps may play")
                    } catch { logLine("[host] audio: the session did not end: \(error.localizedDescription)") }
                }
                end()
            }
        }
    }

    private func set(_ on: Bool) {
        // A loss is always told, because the engine starts with the sound on.
        if on && has { return }
        has = on
        logLine("[host] audio: the sound \(on ? "is here" : "went")")
        _ = boink_engine_app(UInt32(on ? BOINK_APP_AUDIO_BACK : BOINK_APP_AUDIO_LOST), 0)
    }
}

/// The life of the app for its game, sounds and saves. A paused app (a call, the app switcher, the notification center) draws no frame.
/// A hidden one gives its windows back too, and its saves are on the disk before the system can end it.
@MainActor enum GameLife {
    private static let flushMs: UInt32 = 2000

    static func start() {
        on(UIApplication.willResignActiveNotification) { active(false) }
        on(UIApplication.didBecomeActiveNotification) { active(true) }
        on(UIApplication.didEnterBackgroundNotification) { hidden() }
        on(UIApplication.willEnterForegroundNotification) { shown() }
        on(UIApplication.willTerminateNotification) { flush() }
    }

    private static func on(_ name: Notification.Name, _ body: @escaping @MainActor () -> Void) {
        // No queue: the system can stop the process right after its notification.
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in MainActor.assumeIsolated { body() } }
    }

    private static func active(_ now: Bool) {
        LiveHost.shared.frames.visible(now)
        logLine("[host] \(now ? "active" : "inactive"): frames=\(LiveHost.shared.frames.refreshes)")
        LiveHost.shared.devices.focus(now)
        if now { Sound.shared.ask() }
    }

    private static func hidden() {
        GpuSurfaceView.windows(away: true)
        _ = boink_engine_app(UInt32(BOINK_APP_HIDDEN), 0)
        Sound.shared.release()
        flush()
        logLine("[host] hidden: frames=\(LiveHost.shared.frames.refreshes)")
    }

    private static func shown() {
        logLine("[host] shown: frames=\(LiveHost.shared.frames.refreshes)")
        GpuSurfaceView.windows(away: false)
        _ = boink_engine_app(UInt32(BOINK_APP_SHOWN), 0)
        Sound.shared.ask()
    }

    private static func flush() {
        if boink_engine_app(UInt32(BOINK_APP_FLUSH), flushMs) == 0 { logLine("[host] the saves were not on the disk in \(flushMs) ms") }
    }
}
