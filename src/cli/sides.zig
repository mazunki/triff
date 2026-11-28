const std = @import("std");
const Io = std.Io;
const cliparse = @import("vex").cliparse;
const m = @import("tri");
const Context = @import("context.zig").Context;

pub const Sides = struct {
    base: m.tree.Side,
    ours: m.tree.Side,
    theirs: m.tree.Side,

    pub fn open(ctx: *Context, parsed: *const cliparse.ParsedArgs, walk_all: bool) !Sides {
        const io, const a = .{ ctx.io, ctx.arena };
        const ours_path = parsed.positional(0).?;
        const theirs_path = parsed.positional(1).?;
        const ours_kind = (try Io.Dir.cwd().statFile(io, ours_path, .{})).kind;

        if (ours_kind != .directory) {
            const rel = std.fs.path.basename(ours_path);
            return .{
                .base = if (parsed.flagValue("base")) |p| try m.tree.open(io, a, p, .{ .rel = rel }) else .none,
                .ours = try m.tree.open(io, a, ours_path, .{}),
                .theirs = try m.tree.open(io, a, theirs_path, .{ .rel = rel }),
            };
        }
        var s: Sides = .{
            .base = if (parsed.flagValue("base")) |p| try m.tree.open(io, a, p, .{}) else .none,
            .ours = undefined,
            .theirs = try m.tree.open(io, a, theirs_path, .{}),
        };
        const scope = try a.create(std.array_hash_map.String(void));
        scope.* = try m.tree.topLevel(a, &.{ &s.base, &s.theirs });
        s.ours = try m.tree.open(io, a, ours_path, .{ .scope = if (walk_all) null else scope });
        return s;
    }
};
