const std = @import("std");
const Io = std.Io;
const cliparse = @import("vex").cliparse;
const m = @import("tri");
const Context = @import("context.zig").Context;

fn unpacked(ctx: *Context, path: []const u8) ![]const u8 {
    if (!m.archive.isZip(path)) return path;
    return m.archive.unpack(ctx.io, ctx.arena, path, try ctx.tempDir());
}

pub const orig_flags = [_]cliparse.Flag{
    .{ .name = "orig-file", .summary = "without -b, use ours.orig as the base if it's there (default on)" },
    .{ .name = "orig-suffix", .value = .text, .hint = "suffix", .summary = "what marks that file (default .orig)" },
};

pub const Sides = struct {
    base: m.tree.Side,
    ours: m.tree.Side,
    theirs: m.tree.Side,
    base_found: bool = false,

    pub fn open(ctx: *Context, parsed: *const cliparse.ParsedArgs, walk_all: bool) !Sides {
        const io, const a = .{ ctx.io, ctx.arena };
        const ours_arg = parsed.positional(0).?;
        const theirs_arg = parsed.positional(1).?;
        const base_arg = parsed.flagValue("base") orelse try origFile(ctx, parsed, ours_arg);
        const ours_path = try unpacked(ctx, ours_arg);
        const theirs_path = try unpacked(ctx, theirs_arg);
        const base_path = if (base_arg) |p| try unpacked(ctx, p) else null;
        const ours_kind = (try Io.Dir.cwd().statFile(io, ours_path, .{})).kind;

        var s: Sides = undefined;
        if (ours_kind != .directory) {
            const rel = std.fs.path.basename(ours_path);
            s = .{
                .base = if (base_path) |p| try m.tree.open(io, a, p, .{ .rel = rel }) else .none,
                .ours = try m.tree.open(io, a, ours_path, .{}),
                .theirs = try m.tree.open(io, a, theirs_path, .{ .rel = rel }),
            };
        } else {
            s = .{
                .base = if (base_path) |p| try m.tree.open(io, a, p, .{}) else .none,
                .ours = undefined,
                .theirs = try m.tree.open(io, a, theirs_path, .{}),
            };
            const scope = try a.create(std.array_hash_map.String(void));
            scope.* = try m.tree.topLevel(a, &.{ &s.base, &s.theirs });
            s.ours = try m.tree.open(io, a, ours_path, .{ .scope = if (walk_all) null else scope });
        }
        // shown by the names given, not the temporary folders
        s.ours.path = ours_arg;
        s.theirs.path = theirs_arg;
        if (base_arg) |p| s.base.path = p;
        s.base_found = base_arg != null and parsed.flagValue("base") == null;
        return s;
    }

    pub fn orig(ctx: *Context, parsed: *const cliparse.ParsedArgs, path: []const u8) ![]const u8 {
        const suffix = parsed.flagValue("orig-suffix") orelse ctx.settings.orig_suffix orelse ".orig";
        return std.mem.concat(ctx.arena, u8, &.{ std.mem.trimEnd(u8, path, "/"), suffix });
    }

    fn origFile(ctx: *Context, parsed: *const cliparse.ParsedArgs, ours: []const u8) !?[]const u8 {
        if (!(parsed.flagBool("orig-file") orelse ctx.settings.orig_file orelse true)) return null;
        const path = try orig(ctx, parsed, ours);
        Io.Dir.cwd().access(ctx.io, path, .{}) catch return null;
        return path;
    }
};
