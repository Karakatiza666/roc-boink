; The shared GPU spec list (docs/design/gpu-worker-design.md 9.1), the textures (6.4): a Depth32
; texture with Target and Sampled, round trips of R8 layers with two levels and of a volume (a
; kernel reads every texel back), generated mips, a cube of Rg8, a buffer with the Indirect usage,
; Invalid for layers on D2 and for a sampler with anisotropy and Nearest (core), Unsupported for
; bytes in a depth format, an R8 storage texture, mips of R32Float and 2 samples (the host), and status 3 for every
; kind of 138 to 149 that no host has yet (132 to 149 on DVUI). Every host with a GPU path runs it.
(test "GPU textures: dimensions, levels, generated mips, Invalid and Unsupported answers"
  (setup
    (app "tests/spec/gpu.roc")
    (app "tests/spec/gpu_dvui/app.roc" dvui)
    (hosts web blitz dvui))
  (steps
    (only dvui (host sim))
    (click (css "#textures"))
    ; the DVUI app also asks for 132 to 135, the render kinds: DVUI has no render path
    (only web (until 20000 (expect-text (css "#log") "depth target made; layers 10,20,30,40,50,60,70,80,90,100; cube made; volume 1,2,3,4,5,6,7,8,9; generated 0,100,200,100,100; indirect made; layers on D2 invalid; depth bytes unsupported; r8 storage unsupported; R32Float mips unsupported; 2 samples unsupported; sampler invalid; 138 to 149 unsupported")))
    (only blitz (until 20000 (expect-text (css "#log") "depth target made; layers 10,20,30,40,50,60,70,80,90,100; cube made; volume 1,2,3,4,5,6,7,8,9; generated 0,100,200,100,100; indirect made; layers on D2 invalid; depth bytes unsupported; r8 storage unsupported; R32Float mips unsupported; 2 samples unsupported; sampler invalid; 138 to 149 unsupported")))
    (only dvui (until 20000 (expect-text (css "#log") "depth target made; layers 10,20,30,40,50,60,70,80,90,100; cube made; volume 1,2,3,4,5,6,7,8,9; generated 0,100,200,100,100; indirect made; layers on D2 invalid; depth bytes unsupported; r8 storage unsupported; R32Float mips unsupported; 2 samples unsupported; sampler invalid; 132 to 149 unsupported")))
    (expect-law)))
