; `Asset.upload!` (tests/spec/AssetPage.roc): parts of files into buffers, levels and pictures, what
; an upload refuses, and an upload of 6 MiB during which its file is closed, its buffer is freed or
; its task is canceled. One display frame takes 4 MiB, and frames come only with `advance`, so the
; upload waits there.
; web-addons: webgpu
(test "Asset.upload!: buffers, textures, pictures, and changes during an upload"
  (setup
    (app "tests/spec/asset.roc")
    (app "tests/spec/asset_dvui.roc" dvui)
    (hosts web blitz dvui))
  (steps
    (only dvui (host sim))
    (click (css "#ranges"))
    (until 10000 (expect-text (css "#log") "raw ....2345....; inflated ........0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF; up to the end ....9A"))
    (click (css "#clear"))
    (click (css "#levels"))
    (until 10000 (expect-text (css "#log") "level 1 1,2,3,4; level 2 5; other layer 0,0,0,0; rect 0,0,0,0,0,0,0,0,0,1,0,0,0,2,0,0"))
    (click (css "#clear"))
    (click (css "#pictures"))
    (until 10000 (expect-text (css "#log") "exact 71114755,28415095,2427115,2157542495,705556691; no mips 0; mips 40,80,120,160 and 100; other layer 0"))
    (click (css "#clear"))
    (click (css "#wrong"))
    (until 10000 (expect-text (css "#log") "buffers invalid, invalid, invalid, invalid; slices invalid, invalid, invalid; levels invalid, invalid, invalid, invalid; rects invalid, invalid, invalid, invalid, invalid; right ok, ok, ok"))
    (click (css "#clear"))
    (advance 16)
    (click (css "#slow"))
    (until 10000 (expect-text (css "#log") "uploading"))
    (only web blitz (wait 200))
    ; DVUI's simulation has no time of its own: every answer that needs no frame.
    (only dvui (host await-work))
    (expect-text (css "#log") "uploading")
    (click (css "#close"))
    (until 10000 (expect-text (css "#log") "uploading | closed"))
    (advance 16)
    (until 10000 (expect-text (css "#log") "uploading | closed | uploaded: ok"))
    (click (css "#end"))
    (until 10000 (expect-text (css "#log") "uploading | closed | uploaded: ok | ends with 0,0,0,7"))
    (click (css "#clear"))
    (advance 16)
    (click (css "#slow"))
    (until 10000 (expect-text (css "#log") "uploading"))
    (click (css "#free"))
    (until 10000 (expect-text (css "#log") "uploading | freed"))
    (advance 16)
    (until 10000 (expect-text (css "#log") "uploading | freed | uploaded: invalid"))
    (click (css "#clear"))
    (advance 16)
    ; No part may be written before the cancel: the parts that wait for a frame are still written
    ; after it, and the last part must not be one of them. Blitz writes parts before the next step,
    ; so it takes the room before the click.
    (only blitz (host upload-room 0))
    (click (css "#slow"))
    ; DVUI's `until` waits for the answers first, so no part may be written before the next frame.
    (only dvui (host upload-room 0))
    (until 10000 (expect-text (css "#log") "uploading"))
    (click (css "#stop"))
    (advance 16)
    (click (css "#end"))
    (until 10000 (expect-text (css "#log") "uploading | stopped | ends with 0,0,0,0"))
    (expect-law)))
