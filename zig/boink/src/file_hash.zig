//! The hash of what a build reads, for the keys of what boink stores.

const std = @import("std");

/// Not `std.hash.Wyhash`: a file that has the constants of Wyhash, such as a program or a library that uses
/// it, can set a third of its state to 0. Then a change before that place gives the same hash.
pub const FileHash = std.hash.XxHash64;

test "FileHash: a change before a file with the constants of Wyhash" {
    const wyhash_constants = [_]u64{ 0xa0761d6478bd642f, 0xe7037ed1a0b428db, 0x8ebc6af09c88c6e3, 0x589965cc75374cc3 };
    // At each place that the constants can have in the blocks of the hash.
    for (0..48) |place| {
        var hashes: [2]u64 = undefined;
        for (&hashes, [_][]const u8{ "none", "../x" }) |*out, text| {
            var h: FileHash = .init(0);
            h.update(text);
            const pad: [48]u8 = @splat('a');
            h.update(pad[0..place]);
            for (0..64) |_| {
                h.update(std.mem.asBytes(&wyhash_constants));
                h.update("8 bytes ");
            }
            out.* = h.final();
        }
        try std.testing.expect(hashes[0] != hashes[1]);
    }
}
