const std = @import("std");
const str = []const u8;
const Io = std.Io;
const Allocator = std.mem.Allocator;
const cliparse = @import("vex").cliparse;
const m = @import("tri");
const Context = @import("../cli/context.zig").Context;
const output = @import("../cli/output.zig");
const Sides = @import("../cli/sides.zig").Sides;
const render = @import("../term/render.zig");

const eqlOpt = m.formats.keyed.eqlOpt;

const View = struct {
    t: std.Io.Terminal,
    width: ?usize,
    look: ?render.Look,
};

pub const command: cliparse.Command = .{
    .name = "diff",
    .summary = "show base->ours and base->theirs for every changed file (ours->theirs without a base)",
    .flags = &.{
        .{ .name = "base", .short = 'b', .value = .path, .summary = "common ancestor" },
        .{ .name = "file", .short = 'f', .value = .text, .hint = "rel", .summary = "only this path inside the trees" },
        .{ .name = "side-by-side", .short = 'y', .summary = "two columns (default: delta's side-by-side)" },
        .{ .name = "line-numbers", .summary = "line numbers (default: delta's line-numbers)" },
        .{ .name = "width", .short = 'W', .value = .int, .hint = "cols", .summary = "line width for -y (default: the terminal's)" },
        output.color_flag,
        output.theme_flag,
    },
    .positionals = @import("merging.zig").sides,
    .handler = handle,
};

fn handle(ctx_ptr: *anyopaque, parsed: *const cliparse.ParsedArgs) !void {
    return run(Context.from(ctx_ptr), parsed, null);
}

// side_by_side: the default in place of the config's, for commands that differ
pub fn run(ctx: *Context, parsed: *const cliparse.ParsedArgs, side_by_side: ?bool) !void {
    const s = try Sides.open(ctx, parsed, false);

    var buf: [8192]u8 = undefined;
    var out: Io.File.Writer = .init(.stdout(), ctx.io, &buf);
    const t = try output.terminal(ctx, parsed, &out.interface);
    const sbs = parsed.flagBool("side-by-side") orelse side_by_side orelse ctx.settings.side_by_side;
    const view: View = .{
        .t = t,
        .width = if (sbs) try parsed.flagInt("width", usize) orelse output.width(ctx) else null,
        .look = try output.look(ctx, parsed, t),
    };
    if (parsed.flagValue("file")) |rel| {
        try one(ctx, view, &s, rel);
    } else {
        var all: std.array_hash_map.String(void) = .empty;
        for ([_]*const m.tree.Side{ &s.base, &s.ours, &s.theirs }) |side| {
            if (side.kind == .none) continue;
            for (side.files.keys()) |rel| try all.put(ctx.arena, rel, {});
        }
        const rels = all.keys();
        m.tree.sortPaths(rels);
        for (rels) |rel| try one(ctx, view, &s, rel);
    }
    try out.interface.flush();
}

fn one(ctx: *Context, v: View, s: *const Sides, rel: str) !void {
    var arena: std.heap.ArenaAllocator = .init(ctx.gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const ours = try read(ctx, a, &s.ours, rel);
    const theirs = try read(ctx, a, &s.theirs, rel);
    if (s.base.kind == .none) {
        if (!eqlOpt(ours, theirs)) try pair(a, v, rel, "ours", ours, "theirs", theirs);
        return;
    }
    const base = try read(ctx, a, &s.base, rel);
    if (!eqlOpt(base, ours)) try pair(a, v, rel, "base", base, "ours", ours);
    if (!eqlOpt(base, theirs)) try pair(a, v, rel, "base", base, "theirs", theirs);
}

fn read(ctx: *Context, a: Allocator, side: *const m.tree.Side, rel: str) !?str {
    return if (side.has(rel)) try side.read(ctx.io, a, rel) else null;
}

fn isBinary(x: ?str) bool {
    return if (x) |bytes| !m.tree.isText(bytes) else false;
}

fn pair(a: Allocator, v: View, rel: str, xs: str, x: ?str, ys: str, y: ?str) !void {
    const w = v.t.writer;
    const xl = if (x == null) "/dev/null" else try std.fmt.allocPrint(a, "{s}/{s}", .{ xs, rel });
    const yl = if (y == null) "/dev/null" else try std.fmt.allocPrint(a, "{s}/{s}", .{ ys, rel });
    if (isBinary(x) or isBinary(y)) {
        try v.t.setColor(.bold);
        try w.print("binary {s} and {s} differ\n", .{ xl, yl });
        try v.t.setColor(.reset);
        return;
    }
    if (v.width) |width| {
        try render.sideBySide(a, v.t, x orelse "", y orelse "", xl, yl, width);
    } else if (v.look) |lk| {
        try render.delta_diff(a, w, x orelse "", y orelse "", xl, yl, lk);
    } else {
        try render.unified(a, v.t, x orelse "", y orelse "", xl, yl, .{});
    }
}
