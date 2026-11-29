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
    label: str,
    context: usize,
    plain: bool,
};

pub const default_label = "{side}/{rel}";

pub const context_flag: cliparse.Flag = .{ .name = "context", .group = "showing", .short = 'U', .value = .int, .hint = "n", .summary = "unchanged lines around each change", .default = "3" };
pub const plain_flag: cliparse.Flag = .{ .name = "plain", .group = "showing", .short = 'm', .summary = "only the changed lines, unified and undecorated", .description = "only the changed lines: unified, no context (unless -U), no @@ lines, boxes or line numbers" };

pub const command: cliparse.Command = .{
    .name = "diff",
    .summary = "show base->ours and base->theirs for every changed file (ours->theirs without a base)",
    .flags = &.{
        .{ .name = "base", .short = 'b', .value = .path, .summary = "common ancestor" },
        @import("../cli/sides.zig").orig_flags[0],
        @import("../cli/sides.zig").orig_flags[1],
        .{ .name = "file", .short = 'f', .value = .text, .hint = "rel", .summary = "only this path inside the trees" },
        .{ .name = "side-by-side", .group = "showing", .short = 'y', .summary = "two columns", .default = "delta's" },
        .{ .name = "line-numbers", .group = "showing", .summary = "line numbers", .default = "delta's" },
        .{ .name = "width", .group = "showing", .short = 'W', .value = .int, .hint = "cols", .summary = "line width for -y", .default = "the terminal's" },
        context_flag,
        plain_flag,
        output.grouped(output.color_flag, "showing"),
        output.grouped(output.theme_flag, "showing"),
    },
    .usages = &.{ &.{}, &.{"base"} },
    .positionals = @import("merging.zig").sides,
    .handler = handle,
};

fn handle(ctx_ptr: *anyopaque, parsed: *const cliparse.ParsedArgs) !void {
    return run(Context.from(ctx_ptr), parsed, .{});
}

// for triff; a configured label still wins
pub const Defaults = struct {
    side_by_side: ?bool = null,
    label: str = default_label,
};

pub fn run(ctx: *Context, parsed: *const cliparse.ParsedArgs, d: Defaults) !void {
    const s = try Sides.open(ctx, parsed, false);

    var buf: [8192]u8 = undefined;
    var out: Io.File.Writer = .init(.stdout(), ctx.io, &buf);
    const t = try output.terminal(ctx, parsed, &out.interface);
    const plain = parsed.flagBool("plain") orelse ctx.settings.plain orelse false;
    const sbs = parsed.flagBool("side-by-side") orelse if (plain) false else d.side_by_side orelse ctx.settings.side_by_side;
    const view: View = .{
        .t = t,
        .width = if (sbs) try parsed.flagInt("width", usize) orelse output.width(ctx) else null,
        .look = if (plain) null else try output.look(ctx, parsed, t),
        .label = ctx.settings.label orelse d.label,
        .context = if (plain) try parsed.flagInt("context", usize) orelse 0 else try output.context(ctx, parsed),
        .plain = plain,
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
    const ours: Shown = .{ .side = &s.ours, .name = "ours", .text = try read(ctx, a, &s.ours, rel) };
    const theirs: Shown = .{ .side = &s.theirs, .name = "theirs", .text = try read(ctx, a, &s.theirs, rel) };
    if (s.base.kind == .none) {
        if (!eqlOpt(ours.text, theirs.text)) try pair(a, v, rel, ours, theirs);
        return;
    }
    const base: Shown = .{ .side = &s.base, .name = "base", .text = try read(ctx, a, &s.base, rel) };
    if (!eqlOpt(base.text, ours.text)) try pair(a, v, rel, base, ours);
    if (!eqlOpt(base.text, theirs.text)) try pair(a, v, rel, base, theirs);
}

const Shown = struct {
    side: *const m.tree.Side,
    name: str,
    text: ?str,
};

fn label(a: Allocator, template: str, x: Shown, rel: str) !str {
    if (x.text == null) return "/dev/null";
    const own = x.side.sub(rel);
    const path = if (x.side.kind == .file) x.side.path else try std.fs.path.join(a, &.{ x.side.path, own });
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < template.len) {
        const fill: ?str = for ([_]struct { str, str }{
            .{ "{side}", x.name },
            .{ "{rel}", rel },
            .{ "{path}", path },
            .{ "{name}", std.fs.path.basename(own) },
        }) |p| {
            if (std.mem.startsWith(u8, template[i..], p[0])) {
                i += p[0].len;
                break p[1];
            }
        } else null;
        if (fill) |f| try out.appendSlice(a, f) else {
            try out.append(a, template[i]);
            i += 1;
        }
    }
    return out.items;
}

fn read(ctx: *Context, a: Allocator, side: *const m.tree.Side, rel: str) !?str {
    return if (side.has(rel)) try side.read(ctx.io, a, rel) else null;
}

fn isBinary(x: ?str) bool {
    return if (x) |bytes| !m.tree.isText(bytes) else false;
}

fn pair(a: Allocator, v: View, rel: str, xs: Shown, ys: Shown) !void {
    const w = v.t.writer;
    const x = xs.text;
    const y = ys.text;
    const xl = try label(a, v.label, xs, rel);
    const yl = try label(a, v.label, ys, rel);
    if (isBinary(x) or isBinary(y)) {
        try v.t.setColor(.bold);
        try w.print("binary {s} and {s} differ\n", .{ xl, yl });
        try v.t.setColor(.reset);
        return;
    }
    if (v.width) |width| {
        try render.sideBySide(a, v.t, x orelse "", y orelse "", xl, yl, width, v.context);
    } else if (v.look) |lk| {
        try render.delta_diff(a, w, x orelse "", y orelse "", xl, yl, lk);
    } else {
        try render.unified(a, v.t, x orelse "", y orelse "", xl, yl, .{ .context = v.context, .hunk_header = !v.plain });
    }
}
