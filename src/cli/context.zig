const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const config = @import("config.zig");

pub const Context = struct {
    io: Io,
    gpa: Allocator,
    arena: Allocator,
    env: *std.process.Environ.Map,
    settings: config.Settings = .{},

    pub fn from(ptr: *anyopaque) *Context {
        return @ptrCast(@alignCast(ptr));
    }
};
