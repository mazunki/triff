const std = @import("std");
const str = []const u8;
const Io = std.Io;
const Allocator = std.mem.Allocator;
const diff = @import("../diff.zig");
const formats = @import("../formats.zig");
const keyed = formats.keyed;
const Side = @import("../tree.zig").Side;
const plan = @import("../plan.zig");
const ctx_mod = @import("ctx.zig");
const Ctx = ctx_mod.Ctx;

pub fn file(c: *Ctx, rel: str, b: ?str, o: str, t: str) !plan.What {
    const has_base = b != null and c.base.has(b);
    const ours = try c.text(c.ours, o);
    const theirs = try c.text(c.theirs, t);
    const base: ?str = if (has_base) try c.text(c.base, b.?) else "";

    const conflict = struct {
        fn f(with_base: bool, cause: plan.Conflict.Cause) plan.What {
            return if (with_base) .{ .both_modified = .{ .cause = cause } } else .{ .both_added = .{ .cause = cause } };
        }
    }.f;
    if (ours == null or theirs == null or base == null) return conflict(has_base, .binary);

    if (!c.opts.dumb) if (formats.forPath(rel)) |fmt| if (try keyed.merge(c.a, fmt, base.?, ours.?, theirs.?, .{
        .drop_new_keys = c.opts.drop_new_keys,
        .prefer = c.opts.prefer,
    })) |m| {
        const w: plan.Written = .{ .before = ours.?, .content = m.text, .keyed = .{ .notes = m.notes, .settings = m.settings } };
        if (m.conflicts > 0) return conflict(has_base, .{ .keyed = .{ .written = w, .count = m.conflicts } });
        return .{ .merged = w };
    };

    const m = try diff.merge3(c.a, base.?, ours.?, theirs.?, .{});
    if (m.conflicts == 0) return .{ .merged = .{ .before = ours.?, .content = m.text } };
    return conflict(has_base, .{ .text = .{ .markers = m.text, .count = m.conflicts } });
}

pub fn keptSettings(c: *Ctx, rel: str) !?plan.Keyed {
    if (c.opts.dumb) return null;
    const fmt = formats.forPath(rel) orelse return null;
    if (!c.base.has(rel) or !c.ours.has(rel)) return null;
    const base = try c.text(c.base, rel) orelse return null;
    const ours = try c.text(c.ours, rel) orelse return null;
    const cs = try keyed.changes(c.a, fmt, base, ours) orelse return null;
    var notes: std.ArrayList(keyed.Note) = .empty;
    var settings: std.ArrayList(keyed.Setting) = .empty;
    for (cs) |ch| {
        const before = ch.before orelse continue;
        const after = ch.after orelse continue;
        if (keyed.isVersionStamp(ch.key)) continue;
        try notes.append(c.a, .{ .tag = .ours, .key = ch.key, .base = before, .ours = after });
        try settings.append(c.a, .{ .key = ch.key, .base = before, .ours = after, .theirs = before, .merged = after });
    }
    if (notes.items.len == 0) return null;
    return .{ .notes = notes.items, .settings = settings.items };
}

// `was` is where ours and base have it, if it moved
pub fn remerge(io: Io, a: Allocator, base: *const Side, ours: *const Side, theirs: *const Side, rel: str, was: str, opts: plan.Options, choices: *const std.array_hash_map.String(keyed.Choice)) !str {
    const fmt = formats.forPath(rel).?;
    const b = if (base.has(was)) try base.read(io, a, was) else if (base.has(rel)) try base.read(io, a, rel) else "";
    const m = try keyed.merge(a, fmt, b, try ours.read(io, a, was), try theirs.read(io, a, rel), .{
        .drop_new_keys = opts.drop_new_keys,
        .prefer = opts.prefer,
        .choices = choices,
    });
    return m.?.text;
}
