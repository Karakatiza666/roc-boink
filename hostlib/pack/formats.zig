//! The formats of the packed slices that a build of this checkout reads, as one text. `libboink_packs`
//! has the text in its bytes, and `boink build` looks for it there before it puts the library beside an
//! app: a library of an older build would start and show no picture. pack.zig checks it against its
//! table of decoders, so a new version of a coder changes it.
pub const mark = "boink:packs.formats=1.1,2.1,3.1,4.2,5.1,7.1;";
