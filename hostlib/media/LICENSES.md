# Licenses of the C file of libboink_media

`image.c` includes one C file. It is not in this repository. The build downloads it at a fixed commit (build.zig.zon)
and checks the package hash of the download. The files of the sounds are in `AUDIO-LICENSES.md`.

| File | Version | Source | SHA-256 of the file | License |
| --- | --- | --- | --- | --- |
| `stb_image.h` | 2.34 | `nothings/stb`, branch `dev`, commit `142a31d651b375e93e1c43db82b1c9b49d59c126` | `ff83dae9b654ba3ae6d74f676dd83b6efccbfa8e208c85a8ae61ae4b5378b70c` | MIT, or public domain |

The pictures in `testdata/` are our own patterns, and the `.rgba` files are their texels as Chromium decodes them.

## stb_image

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
