//! `dlopen` of the libraries that a host takes at run time (`libboink_gpu`, `libboink_media`, the
//! text engine of the system).

const builtin = @import("builtin");

const impl = if (builtin.os.tag == .windows) struct {
    extern "kernel32" fn LoadLibraryA(path: [*:0]const u8) callconv(.winapi) ?*anyopaque;
    extern "kernel32" fn GetProcAddress(lib: *anyopaque, name: [*:0]const u8) callconv(.winapi) ?*anyopaque;
    fn open(path: [*:0]const u8) ?*anyopaque {
        return LoadLibraryA(path);
    }
    fn sym(lib: *anyopaque, name: [*:0]const u8) ?*anyopaque {
        return GetProcAddress(lib, name);
    }
} else struct {
    extern fn dlopen(path: [*:0]const u8, flags: c_int) ?*anyopaque;
    extern fn dlsym(lib: *anyopaque, name: [*:0]const u8) ?*anyopaque;
    fn open(path: [*:0]const u8) ?*anyopaque {
        return dlopen(path, 2); // RTLD_NOW
    }
    fn sym(lib: *anyopaque, name: [*:0]const u8) ?*anyopaque {
        return dlsym(lib, name);
    }
};

pub const open = impl.open;
pub const sym = impl.sym;
