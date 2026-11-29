const std = @import("std");
const str = []const u8;
const Io = std.Io;
const Allocator = std.mem.Allocator;
const tree = @import("tree.zig");
const Side = tree.Side;
const keyed = @import("formats.zig").keyed;
const name = @import("name.zig");
const Ctx = @import("plan/ctx.zig").Ctx;
const renames = @import("plan/renames.zig");
const merging = @import("plan/merge.zig");
const counting = @import("plan/stat.zig");

pub const remerge = merging.remerge;

pub const Kind = enum {
    added,
    modified,
    deleted,
    renamed,
    update,
    merged,
    both_modified,
    both_added,
    deleted_by_them,
    deleted_by_us,
    disabled,
    skipped,
    kept,

    pub fn label(k: Kind) str {
        return switch (k) {
            inline else => |t| comptime blk: {
                var buf: [@tagName(t).len]u8 = @tagName(t)[0..].*;
                std.mem.replaceScalar(u8, &buf, '_', ' ');
                const out = buf;
                break :blk &out;
            },
        };
    }
};

pub const statBetween = counting.between;

pub const Stat = struct {
    add: usize = 0,
    del: usize = 0,
    mod: usize = 0,

    pub fn plus(x: Stat, y: Stat) Stat {
        return .{ .add = x.add + y.add, .del = x.del + y.del, .mod = x.mod + y.mod };
    }
};

pub const Keyed = struct {
    notes: []const keyed.Note,
    settings: []const keyed.Setting,
};

pub const Written = struct {
    before: str,
    content: str,
    keyed: ?Keyed = null,
};

pub const Conflict = struct {
    pub const Cause = union(enum) {
        binary,
        text: struct { markers: str, count: usize },
        keyed: struct { written: Written, count: usize },
    };
    cause: Cause,
    old: ?str = null,
};

pub const Moved = struct {
    old: str,
    merge: ?Written = null,
};

pub const Disabled = struct {
    pub const Why = enum {
        older,
        changed,
        offered,
    };
    why: Why,
    old: ?str = null,
    dest: str,
};

pub const Skipped = union(enum) {
    removed_older,
    custom: str,
    newer: str,
};

pub const Kept = union(enum) {
    settings: Keyed,
    edited: ?Stat,
    removed,
    disabled: str,
    // rel is yours, this is what it took the place of
    replaced: str,
    only_ours: ?Stat,
};

pub const What = union(Kind) {
    added: ?Stat,
    modified: ?Stat,
    deleted: ?Stat,
    renamed: Moved,
    update: Moved,
    merged: Written,
    both_modified: Conflict,
    both_added: Conflict,
    deleted_by_them,
    deleted_by_us,
    disabled: Disabled,
    skipped: Skipped,
    kept: Kept,
};

pub const Action = struct {
    rel: str,
    what: What,

    pub fn kind(act: Action) Kind {
        return act.what;
    }

    pub fn written(act: Action) ?Written {
        return switch (act.what) {
            .merged => |w| w,
            .renamed => |m| m.merge,
            .both_modified, .both_added => |c| switch (c.cause) {
                .keyed => |k| k.written,
                else => null,
            },
            else => null,
        };
    }

    pub fn settings(act: Action) ?Keyed {
        if (act.what == .kept) return switch (act.what.kept) {
            .settings => |k| k,
            else => null,
        };
        return if (act.written()) |w| w.keyed else null;
    }

    pub fn old(act: Action) ?str {
        return switch (act.what) {
            .renamed, .update => |m| m.old,
            .both_modified, .both_added => |c| c.old,
            .disabled => |d| d.old,
            .kept => |k| switch (k) {
                .replaced => |o| o,
                else => null,
            },
            else => null,
        };
    }

    pub fn stat(act: Action) ?Stat {
        return switch (act.what) {
            .added, .modified, .deleted => |s| s,
            .kept => |k| switch (k) {
                .edited, .only_ours => |s| s,
                else => null,
            },
            else => null,
        };
    }
};

pub const Options = struct {
    prefer: keyed.Choice = .ours,
    disabled_suffix: str = ".disabled",
    drop_new_keys: bool = false,
    rename_threshold: f64 = 0.5,
    // also your plain edits and unversioned files of your own (worlds, logs, generated configs)
    every_kept: bool = false,
    dumb: bool = false,
};

pub const Plan = struct {
    actions: []Action,
    dumb: bool = false,
    two_way: bool = false,
};

fn sortedUnion(a: Allocator, xs: *const Side, ys: *const Side) ![]const str {
    var set: std.array_hash_map.String(void) = .empty;
    for (xs.files.keys()) |k| try set.put(a, k, {});
    for (ys.files.keys()) |k| try set.put(a, k, {});
    const keys = try a.dupe(str, set.keys());
    tree.sortPaths(keys);
    return keys;
}

fn onlyOurs(c: *Ctx, actions: *std.ArrayList(Action)) !void {
    const a = c.a;
    const suffix = c.opts.disabled_suffix;
    var told: std.array_hash_map.String(void) = .empty;
    for (actions.items) |act| {
        try told.put(a, act.rel, {});
        if (act.old()) |o| try told.put(a, o, {});
        switch (act.what) {
            .skipped => |s| switch (s) {
                .custom, .newer => |mine| try told.put(a, mine, {}),
                else => {},
            },
            .disabled => |d| try told.put(a, d.dest, {}),
            .kept => |k| if (k == .disabled) try told.put(a, k.disabled, {}),
            else => {},
        }
    }
    // folders the pack ships files in, where a versioned file of yours is likely a mod or pack you added
    var shipped: std.array_hash_map.String(void) = .empty;
    for (c.base.files.keys()) |r| try shipped.put(a, std.fs.path.dirname(r) orelse "", {});
    for (c.ours.files.keys()) |r| {
        if (c.base.has(r) or c.theirs.has(r) or told.contains(r)) continue;
        if (std.mem.endsWith(u8, r, suffix)) {
            const plain = r[0 .. r.len - suffix.len];
            if (c.base.has(plain) or c.theirs.has(plain)) continue;
        }
        if (!c.opts.every_kept) {
            if (!shipped.contains(std.fs.path.dirname(r) orelse "")) continue;
            // a jar or zip of yours, or one with a version in its name; plain text there is mostly generated
            if (try name.identity(a, r, suffix) == null and try c.text(c.ours, r) != null) continue;
        }
        try actions.append(a, .{ .rel = r, .what = .{ .kept = .{ .only_ours = try counting.stat(c, r, c.base, null, c.ours, r) } } });
    }
}

pub fn build(io: Io, a: Allocator, gpa: Allocator, base: *const Side, ours: *const Side, theirs: *const Side, opts: Options) !Plan {
    var ctx: Ctx = .{ .io = io, .a = a, .gpa = gpa, .base = base, .ours = ours, .theirs = theirs, .opts = opts };
    const c = &ctx;
    const suffix = opts.disabled_suffix;

    const Fate = union(enum) { removed, disabled: str };
    var fate: std.array_hash_map.String(Fate) = .empty;
    for (base.files.keys()) |r| {
        if (ours.has(r)) continue;
        const id = try name.identity(a, r, suffix) orelse continue;
        const dis = try std.mem.concat(a, u8, &.{ r, suffix });
        try fate.put(a, id, if (ours.has(dis)) .{ .disabled = dis } else .removed);
    }
    // without a base nothing says what we added
    var custom: std.array_hash_map.String(str) = .empty;
    if (base.kind != .none) for (ours.files.keys()) |r| {
        if (base.has(r) or std.mem.endsWith(u8, r, suffix)) continue;
        const id = try name.identity(a, r, suffix) orelse continue;
        try custom.put(a, id, r);
    };

    const rn = try renames.find(c);

    var actions: std.ArrayList(Action) = .empty;
    for (try sortedUnion(a, base, theirs)) |rel| {
        if (rn.edited_to.contains(rel) or rn.paired_old.contains(rel) or rn.same_disabled.contains(rel)) continue;
        if (rn.newer.get(rel)) |mine| {
            try actions.append(a, .{ .rel = rel, .what = .{ .skipped = .{ .newer = mine } } });
            continue;
        }
        if (rn.pairs.get(rel)) |pr| {
            try actions.append(a, .{ .rel = rel, .what = if (pr.disabled)
                .{ .disabled = .{ .why = .offered, .old = pr.old, .dest = try std.mem.concat(a, u8, &.{ rel, suffix }) } }
            else if (pr.changed)
                .{ .update = .{ .old = pr.old } }
            else
                .{ .renamed = .{ .old = pr.old } } });
            continue;
        }
        if (rn.edited_from.get(rel)) |old| {
            try actions.append(a, .{ .rel = rel, .what = switch (try merging.file(c, rel, old, old, rel)) {
                .merged => |w| .{ .renamed = .{ .old = old, .merge = w } },
                .both_modified => |cf| .{ .both_modified = .{ .cause = cf.cause, .old = old } },
                .both_added => |cf| .{ .both_added = .{ .cause = cf.cause, .old = old } },
                else => unreachable,
            } });
            continue;
        }

        const b: ?str = if (base.has(rel)) rel else null;
        const o: ?str = if (ours.has(rel)) rel else null;
        const t: ?str = if (theirs.has(rel)) rel else null;

        if (try c.same(ours, o, base, b)) {
            if (t == null) {
                try actions.append(a, .{ .rel = rel, .what = .{ .deleted = try counting.stat(c, rel, ours, o, null, null) } });
            } else if (!try c.same(ours, o, theirs, t)) {
                if (b == null and o == null) if (try name.identity(a, rel, suffix)) |id| {
                    if (fate.get(id)) |f| {
                        try actions.append(a, .{ .rel = rel, .what = switch (f) {
                            .disabled => |old| .{ .disabled = .{ .why = .older, .old = old, .dest = try std.mem.concat(a, u8, &.{ rel, suffix }) } },
                            .removed => .{ .skipped = .removed_older },
                        } });
                        continue;
                    }
                    if (custom.get(id)) |mine| {
                        try actions.append(a, .{ .rel = rel, .what = .{ .skipped = .{ .custom = mine } } });
                        continue;
                    }
                };
                const st = try counting.stat(c, rel, ours, o, theirs, t);
                try actions.append(a, .{ .rel = rel, .what = if (b == null) .{ .added = st } else .{ .modified = st } });
            }
            continue;
        }
        if (try c.same(ours, o, theirs, t)) continue;
        if (try c.same(theirs, t, base, b)) {
            if (try merging.keptSettings(c, rel)) |k| {
                try actions.append(a, .{ .rel = rel, .what = .{ .kept = .{ .settings = k } } });
            } else if (o != null) {
                if (opts.every_kept) try actions.append(a, .{ .rel = rel, .what = .{ .kept = .{ .edited = try counting.stat(c, rel, base, b, ours, o) } } });
            } else if (ours.has(try std.mem.concat(a, u8, &.{ rel, suffix }))) {
                try actions.append(a, .{ .rel = rel, .what = .{ .kept = .{ .disabled = try std.mem.concat(a, u8, &.{ rel, suffix }) } } });
            } else if (try name.identity(a, rel, suffix)) |id| {
                if (custom.get(id)) |mine| {
                    try actions.append(a, .{ .rel = mine, .what = .{ .kept = .{ .replaced = rel } } });
                } else try actions.append(a, .{ .rel = rel, .what = .{ .kept = .removed } });
            } else try actions.append(a, .{ .rel = rel, .what = .{ .kept = .removed } });
            continue;
        }

        if (o == null) {
            const dis = try std.mem.concat(a, u8, &.{ rel, suffix });
            try actions.append(a, .{ .rel = rel, .what = if (ours.has(dis))
                .{ .disabled = .{ .why = .changed, .dest = dis } }
            else
                .deleted_by_us });
            continue;
        }
        if (t == null) {
            try actions.append(a, .{ .rel = rel, .what = .deleted_by_them });
            continue;
        }
        var what = try merging.file(c, rel, b, rel, rel);
        if (what == .merged and std.mem.eql(u8, what.merged.before, what.merged.content)) {
            const k = what.merged.keyed orelse continue;
            if (k.settings.len == 0) continue;
            what = .{ .kept = .{ .settings = k } };
        }
        try actions.append(a, .{ .rel = rel, .what = what });
    }
    if (base.kind != .none) try onlyOurs(c, &actions);
    std.mem.sort(Action, actions.items, {}, struct {
        fn lt(_: void, l: Action, r: Action) bool {
            return std.mem.order(u8, l.rel, r.rel) == .lt;
        }
    }.lt);
    return .{ .actions = try actions.toOwnedSlice(a), .dumb = opts.dumb, .two_way = base.kind == .none };
}
