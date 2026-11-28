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
    // unpacked archives, removed when tri exits
    temps: std.ArrayList([]const u8) = .empty,

    pub fn tempDir(ctx: *Context) ![]const u8 {
        var raw: [8]u8 = undefined;
        ctx.io.random(&raw);
        const dir = ctx.env.get("TMPDIR") orelse "/tmp";
        const path = try std.fmt.allocPrint(ctx.arena, "{s}/tri-{x}", .{ dir, raw });
        try ctx.temps.append(ctx.arena, path);
        return path;
    }

    pub fn cleanup(ctx: *Context) void {
        for (ctx.temps.items) |p| Io.Dir.cwd().deleteTree(ctx.io, p) catch {};
        ctx.temps.clearRetainingCapacity();
    }

    pub fn from(ptr: *anyopaque) *Context {
        return @ptrCast(@alignCast(ptr));
    }
};
