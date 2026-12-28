# Licenses of the sound decoders

`decode.c` includes three C files. They are not in this repository. The build downloads them at a
fixed commit (build.zig.zon) and checks the package hash of each download. A web app that uses `core.Audio` has them in
`audio.decode.wasm`.

| File | Version | Source | SHA-256 of the file | License |
| --- | --- | --- | --- | --- |
| `stb_vorbis.c` | 1.25 | `nothings/stb`, branch `dev`, commit `142a31d651b375e93e1c43db82b1c9b49d59c126` | `e2de39615080a5b3bbfe7e0457c28b3f8d577a8251d4e8cfb91474284c5446c2` | MIT, or public domain |
| `dr_mp3.h` | 0.7.5 | `mackron/dr_libs`, commit `dfbebc36e7a17a0f9511798c1bd77d96f0e74413` | `bd539c0cafee96a73b6075607aa3caae375ca1eda7eeb8479b87b33b16212570` | public domain, or MIT-0. Its parts from minimp3 are CC0 1.0 |
| `dr_wav.h` | 0.14.7 | `mackron/dr_libs`, the same commit | `b5e762adf507b1d7ed02bc479475b5520a80522f32fa8e25701c4279e50f5969` | public domain, or MIT-0 |

The commit of stb is on the branch `dev`, because the released version can read out of bounds in a
damaged file (issue 2073 of `nothings/stb`).

The files in `testdata/` are our own sines. LAME 3.100 and libvorbis encoded them, and no code of
these encoders is in this repository.

## stb_vorbis

The text of alternative A, the MIT license:

```
Copyright (c) 2017 Sean Barrett
Permission is hereby granted, free of charge, to any person obtaining a copy of
this software and associated documentation files (the "Software"), to deal in
the Software without restriction, including without limitation the rights to
use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies
of the Software, and to permit persons to whom the Software is furnished to do
so, subject to the following conditions:
The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.
THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## dr_mp3 and dr_wav

The text of alternative 2, the license "MIT No Attribution":

```
Copyright 2023 David Reid

Permission is hereby granted, free of charge, to any person obtaining a copy of
this software and associated documentation files (the "Software"), to deal in
the Software without restriction, including without limitation the rights to
use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies
of the Software, and to permit persons to whom the Software is furnished to do
so.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
