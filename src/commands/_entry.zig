const std = @import("std");
const str = []const u8;
const vex = @import("vex");
const cliparse = vex.cliparse;
const config = @import("../cli/config.zig");
const Context = @import("../cli/context.zig").Context;
const tri = @import("tri.zig");

// pick what to do based on cmd
const entries = [_]cliparse.Command{
    tri.command,
    standalone(@import("compare.zig").command),
    standalone(@import("merge.zig").command),
    standalone(@import("triff.zig").command),
};

fn standalone(comptime c: cliparse.Command) cliparse.Command {
    var out = c;
    out.version = tri.version;
    out.man = "tri";
    return out;
}

fn entry(argv0: str) *const cliparse.Command {
    const called = std.fs.path.basename(argv0);
    for (&entries) |*e| if (std.mem.eql(u8, called, e.name)) return e;
    return &entries[0];
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    var ctx: Context = .{ .io = init.io, .gpa = init.gpa, .arena = arena, .env = init.environ_map };
    ctx.settings = config.load(init.io, arena, init.environ_map) catch |err| blk: {
        std.log.warn("config: {t}", .{err});
        break :blk .{};
    };
    defer ctx.cleanup();
    // help and usage hints go to stderr: coloured when that's a terminal, as --color=auto would
    const colour = (vex.term.mode(init.io, .stderr(), .auto, init.environ_map) catch .no_color) == .escape_codes;
    cliparse.runWith(init.gpa, entry(args[0]), &ctx, args[1..], .{ .color = colour }) catch |err| {
        ctx.cleanup();
        if (cliparse.exitCode(err)) |code| std.process.exit(code);
        switch (err) {
            error.FileNotFound => {
                std.log.err("no such file or directory", .{});
                std.process.exit(1);
            },
            error.Quit, error.NoTerminal => std.process.exit(1),
            else => return err,
        }
    };
}
