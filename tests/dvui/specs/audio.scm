; core Audio on DVUI (tests/dvui/apps/audio.roc): decode, play and free with libboink_media, and
; the status of the mixer in the frame input. tests/spec/specs/audio_web.mjs checks the sound itself
; in a browser.
(test "audio: decode, play, free, and the mixer's status in the frame"
  (setup
    (app "tests/dvui/apps/audio.roc" dvui)
    (hosts dvui))
  (steps
    (only dvui (host sim))
    (advance 16)
    (click (css "#ogg"))
    (until 10000 (expect-text (css "#log") "tone.ogg 400000000 2"))
    (click (css "#mp3"))
    (until 10000 (expect-text (css "#log") "tone.mp3 400000000 2"))
    (advance 100)
    (advance 100)
    (advance 100)
    (click (css "#show"))
    (expect-text (css "#log") "running moving")
    (click (css "#free"))
    (until 10000 (expect-text (css "#log") "freed 2"))
    (expect-law)))
