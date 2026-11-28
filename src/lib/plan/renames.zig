const std = @import("std");
const str = []const u8;
const Allocator = std.mem.Allocator;
const diff = @import("../diff.zig");
const name = @import("../name.zig");
const ctx_mod = @import("ctx.zig");
const Ctx = ctx_mod.Ctx;

const Paths = std.array_hash_map.String(str);
const Set = std.array_hash_map.String(void);

pub const Pair = struct {
    old: str,
    changed: bool,
    disabled: bool = false,
};

pub const Renames = struct {
    edited_to: Paths = .empty,
    edited_from: Paths = .empty,
    pairs: std.array_hash_map.String(Pair) = .empty,
    paired_old: Set = .empty,
    newer: Paths = .empty,
    same_disabled: Set = .empty,
};

pub fn find(c: *Ctx) !Renames {
    var r: Renames = .{};
    try edited(c, &r);
    try untouched(c, &r);
    if (c.base.kind == .none) try versions(c, &r);
    return r;
}

fn edited(c: *Ctx, r: *Renames) !void {
    const a = c.a;
    var added: std.ArrayList(str) = .empty;
    for (c.theirs.files.keys()) |f| if (!c.base.has(f)) try added.append(a, f);
    if (added.items.len == 0) return;

    for (c.base.files.keys()) |old| {
        if (c.theirs.has(old) or !c.ours.has(old)) continue;
        if (try c.same(c.ours, old, c.base, old)) continue;

        const old_id = try name.identity(a, old, c.opts.disabled_suffix);
        const ext = std.fs.path.extension(old);
        var best: ?str = null;
        var best_score: f64 = c.opts.rename_threshold;
        for (added.items) |new| {
            if (r.edited_from.contains(new)) continue;
            if (!std.mem.eql(u8, std.fs.path.extension(new), ext)) continue;
            const new_id = try name.identity(a, new, c.opts.disabled_suffix);
            const score: f64 = if (old_id != null and new_id != null and std.mem.eql(u8, old_id.?, new_id.?))
                1.0
            else
                try similarity(c, old, new);
            if (score > best_score or (score == 1.0 and best == null)) {
                best = new;
                best_score = score;
            }
        }
        if (best) |new| {
            try r.edited_to.put(a, old, new);
            try r.edited_from.put(a, new, old);
        }
    }
}

fn similarity(c: *Ctx, old: str, new: str) !f64 {
    if (try c.same(c.base, old, c.theirs, new)) return 1.0;
    var arena: std.heap.ArenaAllocator = .init(c.gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const x = try c.textIn(a, c.base, old) orelse return 0;
    const y = try c.textIn(a, c.theirs, new) orelse return 0;
    return diff.similarity(a, x, y);
}

fn untouched(c: *Ctx, r: *Renames) !void {
    const a = c.a;
    const suffix = c.opts.disabled_suffix;
    var added_by_id: Paths = .empty;
    var added_by_size: std.AutoArrayHashMapUnmanaged(u64, std.ArrayList(str)) = .empty;
    for (c.theirs.files.keys()) |f| {
        if (c.base.has(f) or c.ours.has(f) or r.edited_from.contains(f)) continue;
        if (try name.identity(a, f, suffix)) |id| {
            // two new versions of one name is ambiguous: both stay plain additions
            const gop = try added_by_id.getOrPut(a, id);
            gop.value_ptr.* = if (gop.found_existing) "" else f;
        }
        const gop = try added_by_size.getOrPut(a, try c.size(c.theirs, f));
        if (!gop.found_existing) gop.value_ptr.* = .empty;
        try gop.value_ptr.append(a, f);
    }

    for (c.base.files.keys()) |old| {
        if (c.theirs.has(old) or r.edited_to.contains(old)) continue;
        if (!c.ours.has(old) or !try c.same(c.ours, old, c.base, old)) continue;

        if (try name.identity(a, old, suffix)) |id| {
            if (added_by_id.get(id)) |new| if (new.len > 0 and !r.pairs.contains(new)) {
                try r.pairs.put(a, new, .{ .old = old, .changed = !try c.same(c.base, old, c.theirs, new) });
                try r.paired_old.put(a, old, {});
                continue;
            };
        }
        const same_size = added_by_size.get(try c.size(c.base, old)) orelse continue;
        for (same_size.items) |new| {
            if (r.pairs.contains(new)) continue;
            if (!try c.same(c.base, old, c.theirs, new)) continue;
            try r.pairs.put(a, new, .{ .old = old, .changed = false });
            try r.paired_old.put(a, old, {});
            break;
        }
    }
}

fn versions(c: *Ctx, r: *Renames) !void {
    const a = c.a;
    const suffix = c.opts.disabled_suffix;
    // identity -> our only file of it ("" when there are several)
    var mine: Paths = .empty;
    for (c.ours.files.keys()) |f| {
        if (c.theirs.has(f)) continue;
        const id = try name.identity(a, f, suffix) orelse continue;
        const gop = try mine.getOrPut(a, id);
        gop.value_ptr.* = if (gop.found_existing) "" else f;
    }
    var seen: std.array_hash_map.String(usize) = .empty;
    for (c.theirs.files.keys()) |f| {
        if (c.ours.has(f)) continue;
        const id = try name.identity(a, f, suffix) orelse continue;
        const gop = try seen.getOrPut(a, id);
        gop.value_ptr.* = if (gop.found_existing) gop.value_ptr.* + 1 else 1;
    }
    for (c.theirs.files.keys()) |new| {
        if (c.ours.has(new) or r.pairs.contains(new)) continue;
        const id = try name.identity(a, new, suffix) orelse continue;
        if (seen.get(id).? != 1) continue;
        const old = mine.get(id) orelse continue;
        if (old.len == 0) continue;
        if (name.order(old, new, suffix) == .gt) {
            try r.newer.put(a, new, old);
            continue;
        }
        const disabled = std.mem.endsWith(u8, old, suffix);
        if (disabled and std.mem.eql(u8, old[0 .. old.len - suffix.len], new) and try c.same(c.ours, old, c.theirs, new)) {
            try r.paired_old.put(a, old, {});
            try r.same_disabled.put(a, new, {});
            continue;
        }
        try r.pairs.put(a, new, .{ .old = old, .changed = true, .disabled = disabled });
        try r.paired_old.put(a, old, {});
    }
}
