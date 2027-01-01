; The passes, pipelines, texture writes and formats that a game engine needs, on
; tests/spec/gpu_pass.roc: 4 samples with a resolve, a pass with depth only, dropped contents, one
; level of one layer, compressed blocks, packed vertices, a compare sampler, several pipelines in
; one call, the times of the sections, and textures that follow a surface through a resize. Each
; picture is a 4 by 4 texture that a kernel reads back, and the words are pixels with red in the
; low byte. A device without a capability (compressed formats, Rg11b10Float targets, timestamps)
; gives the same lines, because the app compares each answer with `Render.caps!`.
(test "GPU passes: targets, shapes, writes, formats and textures that follow a surface"
  (setup
    (app "tests/spec/gpu_pass.roc")
    (app "tests/spec/gpu_pass_dvui.roc" dvui)
    (hosts web blitz dvui))
  (steps
    (only dvui (host sim))
    (only dvui (host gpu-surface board 64 48))
    (click (css "#targets"))
    (until 10000 (expect-text (css "#log") "resolved ff0000c8,ff000064,ff000000,ff000064; kept ff0000c8,ff000064,ff000000; dropped 00000000,00000000,00000000; dropped with 1 sample 00000000,00000000"))
    (click (css "#depth"))
    (until 10000 (expect-text (css "#log") "kept depth hides ff000000, shows ff0000ff; kept colour ff0000ff,ffff0000; dropped depth ff000000; the other stays ff0000ff,ffff0000; reversed ff0000ff"))
    (click (css "#shadow"))
    (until 10000 (expect-text (css "#log") "shadow ff003300,ff00ffff; constant bias ff003b00; slope ff000d00 to ff004000"))
    (click (css "#models"))
    (until 10000 (expect-text (css "#log") "alpha test ff0000ff,ff000033; stride 0 ff0000ff,ff0000ff"))
    (click (css "#writes"))
    (until 10000 (expect-text (css "#log") "write 04030201,00000000,00000000,08070605; between passes 04030201,08070605,14131211,00000000,00000000,18171615"))
    (click (css "#views"))
    (until 10000 (expect-text (css "#log") "views ff0000ff,00000000,00000000,ff000033"))
    (click (css "#arrays"))
    (until 10000 (expect-text (css "#log") "array of 1 layer ff201000 1 2 then ff0000ff 1 2; sampled ff0000ff"))
    (click (css "#blocks"))
    (until 10000 (expect-text (css "#log") "bc5 ok; bc7 ok, ok; astc ok, ok; eac ok; limits ok"))
    (click (css "#layout"))
    (until 10000 (expect-text (css "#log") "columns 04030201,ff00050a,33ff33ff,33006633; premultiplied ff0302c6,ff00050a,ffff33ff,ff0066d3"))
    (click (css "#formats"))
    (until 10000 (expect-text (css "#log") "srgb ff00000a; rgba16 sum ffff2050; rg11b10 ok"))
    (click (css "#batch"))
    (until 10000 (expect-text (css "#log") "4 made, equal shapes yes, other shapes no; draws ff0000ff,ffff0000; one bad invalid; none 0"))
    (click (css "#errors"))
    (until 10000 (expect-text (css "#log") "no target invalid command 1; resolve of nothing invalid command 1; resolve of 1 sample invalid command 1; resolve into 4 samples invalid command 1; resolve into another format invalid command 1; resolve into another size invalid command 1; stale resolve invalid command 1; depth of 1 sample invalid command 1; depth with no Target usage invalid command 1; depth as the colour invalid command 1; an unknown flag invalid command 1; 8 words invalid command 1; all flags ran; level 2 of 2 invalid command 1; layer 3 of 3 invalid command 1; past the edge of level 1 invalid command 1; the last texels ran"))
    (click (css "#sections"))
    (until 10000 (expect-text (css "#log") "times ok; reads 1; not asked 0; more work takes longer yes"))
    (click (css "#follow"))
    (until 10000 (expect-text (css "#log") "handles 32x24 64x48 64x48 64x48 1x1 | group ff001820 then ffff1820; resolved 64x48 ff0000ff,ff000000"))
    (click (css "#wider"))
    (only dvui (host gpu-surface board size 128 48))
    (until 10000 (expect-text (css "#log") "handles 32x24 64x48 64x48 64x48 1x1 | group ff001820 then ffff1820; resolved 64x48 ff0000ff,ff000000 | now 128x48; group ff001840 then ffff1840; resolved 128x48 ff0000ff,ff000000; freed invalid command 0; no surface invalid"))
    (expect-law)))
