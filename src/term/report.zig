const std = @import("std");
const str = []const u8;
const Allocator = std.mem.Allocator;
const Terminal = std.Io.Terminal;
const engine = @import("tri");
const plan = engine.plan;
const render = @import("render.zig");
const formats = engine.formats;
const tree = engine.tree;
const keyed = formats.keyed;

const Extra = enum { orange };

const Paint = union(enum) {
    basic: Terminal.Color,
    extra: Extra,
};

fn paint(t: Terminal, p: Paint) !void {
    switch (p) {
        .basic => |c| try t.setColor(c),
        .extra => |e| if (t.mode == .escape_codes) try t.writer.writeAll(switch (e) {
            .orange => "\x1b[38;5;208m",
        }),
    }
}

fn colour(k: plan.Kind) Paint {
    return switch (k) {
        .merged => .{ .extra = .orange },
        else => .{ .basic = basicColour(k) },
    };
}

fn basicColour(k: plan.Kind) Terminal.Color {
    return switch (k) {
        .added => .green,
        .modified => .cyan,
        .deleted => .red,
        .renamed, .update => .magenta,
        .merged => unreachable,
        .both_modified, .both_added, .deleted_by_them => .bright_red,
        .deleted_by_us, .skipped => .bright_black,
        .disabled => .yellow,
        .kept => .blue,
    };
}

fn arrow(t: Terminal, from: str, to: str) !void {
    const same_dir = std.mem.eql(u8, std.fs.path.dirname(from) orelse "", std.fs.path.dirname(to) orelse "");
    try t.writer.print(" {s} ", .{from});
    try t.setColor(.dim);
    try t.writer.writeAll("->");
    try t.setColor(.reset);
    try t.writer.print(" {s}", .{if (same_dir) std.fs.path.basename(to) else to});
}

fn writeNote(t: Terminal, n: str) !void {
    const w = t.writer;
    if (noteColour(n)) |col| {
        const end = std.mem.indexOfScalar(u8, n, ' ') orelse n.len;
        try t.setColor(col);
        try w.writeAll(n[0..end]);
        try t.setColor(.reset);
        try w.writeAll(n[end..]);
    } else {
        try t.setColor(.dim);
        try w.writeAll(n);
        try t.setColor(.reset);
    }
}

fn noteColour(n: str) ?Terminal.Color {
    const tag = n[0 .. std.mem.indexOfScalar(u8, n, ' ') orelse n.len];
    const tags = .{
        .{ "ours", Terminal.Color.green },
        .{ "both", Terminal.Color.yellow },
        .{ "theirs", Terminal.Color.cyan },
        .{ "moved", Terminal.Color.blue },
        .{ "carry", Terminal.Color.blue },
        .{ "gone", Terminal.Color.red },
    };
    inline for (tags) |t| if (std.mem.eql(u8, tag, t[0])) return t[1];
    return null;
}

fn parts(act: plan.Action) []const plan.Kind {
    const K = plan.Kind;
    return switch (act.what) {
        .renamed => |m| if (m.merge != null) &[_]K{ .renamed, .merged } else &[_]K{.renamed},
        .disabled => |d| if (d.old != null) &[_]K{ .renamed, .disabled } else &[_]K{ .modified, .disabled },
        .both_modified => |c| if (c.old != null) &[_]K{ .renamed, .both_modified } else &[_]K{.both_modified},
        inline else => |_, k| &[_]K{k},
    };
}

fn show(a: Allocator, v: ?str) !str {
    const s = v orelse return "-";
    if (std.mem.indexOfScalar(u8, s, '\n') == null) return std.fmt.allocPrint(a, "'{s}'", .{s});
    var it = std.mem.tokenizeScalar(u8, s, '\n');
    var out: std.ArrayList(u8) = .empty;
    try out.append(a, '<');
    var n: usize = 0;
    while (it.next()) |item| : (n += 1) {
        if (n == 4) {
            try out.appendSlice(a, ", …");
            break;
        }
        if (n > 0) try out.appendSlice(a, ", ");
        try out.appendSlice(a, item);
    }
    try out.append(a, '>');
    return out.items;
}

fn settingNotes(a: Allocator, out: *std.ArrayList(str), notes: []const keyed.Note) !void {
    for (notes) |n| try out.append(a, switch (n.tag) {
        .ours => try std.fmt.allocPrint(a, "ours   {s}: {s} -> {s}", .{ n.key, try show(a, n.base), try show(a, n.ours) }),
        .both => try std.fmt.allocPrint(a, "both   {s}: base {s}, ours {s}, theirs {s}; kept ours", .{ n.key, try show(a, n.base), try show(a, n.ours), try show(a, n.theirs) }),
        .moved => try std.fmt.allocPrint(a, "moved  {s} -> {s}: {s}", .{ n.key, n.to.?, try show(a, n.ours) }),
        .gone => try std.fmt.allocPrint(a, "gone   {s}={s} (not in theirs)", .{ n.key, try show(a, n.ours) }),
        .carry => try std.fmt.allocPrint(a, "carry  {s}={s} (only in ours)", .{ n.key, try show(a, n.ours) }),
        .theirs_new => try std.fmt.allocPrint(a, "theirs {s}: {s} over your {s} (new upstream)", .{ n.key, try show(a, n.theirs), try show(a, n.ours) }),
    });
}

pub fn conflictLine(a: Allocator, rel: str, c: plan.Conflict) !str {
    return switch (c.cause) {
        .binary => std.fmt.allocPrint(a, "binary; kept ours, theirs at {s}{s}", .{ rel, tree.sidecar_theirs }),
        .text => |t| std.fmt.allocPrint(a, "{d} conflict(s); kept ours, see {s}{s}", .{ t.count, rel, tree.sidecar_conflict }),
        .keyed => |k| std.fmt.allocPrint(a, "{d} setting(s) both changed", .{k.count}),
    };
}

pub fn actionLine(a: Allocator, act: plan.Action) !str {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, try joined(a, parts(act), false));
    try out.append(a, ' ');
    try out.appendSlice(a, act.rel);
    if (act.old()) |old| try out.print(a, " (was {s})", .{old});
    for (try reasons(a, act)) |r| try out.print(a, "\n    {s}", .{r});
    return out.items;
}

fn reasons(a: Allocator, act: plan.Action) ![]const str {
    var out: std.ArrayList(str) = .empty;
    switch (act.what) {
        .skipped => |s| try out.append(a, switch (s) {
            .removed_older => "you removed an older version",
            .custom => |mine| try std.fmt.allocPrint(a, "you added {s} yourself", .{mine}),
            .newer => |mine| try std.fmt.allocPrint(a, "yours is newer: {s}", .{mine}),
        }),
        .disabled => |d| switch (d.why) {
            .older => try out.append(a, "you disabled an older version"),
            .changed => try out.append(a, "upstream changed a file you disabled"),
            .offered => {},
        },
        .deleted_by_us => try out.append(a, "upstream changed it; stays deleted"),
        .deleted_by_them => try out.append(a, "upstream deleted it; kept yours"),
        .both_modified, .both_added => |c| switch (c.cause) {
            .keyed => |k| try settingNotes(a, &out, k.written.keyed.?.notes),
            else => try out.append(a, try conflictLine(a, act.rel, c)),
        },
        .merged, .renamed => if (act.written()) |w| {
            if (w.keyed) |k| try settingNotes(a, &out, k.notes) else try out.append(a, "text merge");
        },
        .kept => |k| switch (k) {
            .settings => |s| try settingNotes(a, &out, s.notes),
            .removed => try out.append(a, "you removed it"),
            else => {},
        },
        else => {},
    }
    return out.items;
}

fn short(k: plan.Kind) str {
    return switch (k) {
        .added => "add",
        .modified => "mod",
        .deleted => "del",
        .renamed => "ren",
        .update => "upd",
        .merged => "mrg",
        .both_modified => "both mod",
        .both_added => "both add",
        .deleted_by_them => "del by them",
        .deleted_by_us => "del by us",
        .disabled => "dis",
        .skipped => "skip",
        .kept => "kept",
    };
}

// without a base, "both added" claims more than tri knows
fn partName(ps: []const plan.Kind, k: plan.Kind, two_way: bool) str {
    if (two_way and k == .both_added) return "differs";
    return if (ps.len > 1) short(k) else k.label();
}

fn labelLen(ps: []const plan.Kind, two_way: bool) usize {
    var n: usize = 0;
    for (ps, 0..) |k, i| n += partName(ps, k, two_way).len + @as(usize, if (i > 0) 3 else 0);
    return n;
}

fn writeLabel(t: Terminal, ps: []const plan.Kind, two_way: bool) !void {
    for (ps, 0..) |k, i| {
        if (i > 0) try t.writer.writeAll(" + ");
        try paint(t, colour(k));
        try t.writer.writeAll(partName(ps, k, two_way));
        try t.setColor(.reset);
    }
}

fn joined(a: Allocator, ps: []const plan.Kind, two_way: bool) !str {
    var out: std.ArrayList(u8) = .empty;
    for (ps, 0..) |k, i| {
        if (i > 0) try out.appendSlice(a, " + ");
        try out.appendSlice(a, partName(ps, k, two_way));
    }
    return out.items;
}

fn kind(t: Terminal, ps: []const plan.Kind, width: usize, two_way: bool) !void {
    try writeLabel(t, ps, two_way);
    try t.writer.splatByteAll(' ', width - labelLen(ps, two_way));
}

pub const Summary = struct {
    kinds: std.EnumSet(plan.Kind) = .initMany(&.{ .added, .modified, .deleted, .update, .renamed, .kept }),
    min: usize = 20,
    depth: usize = 3,

    pub const none: Summary = .{ .kinds = .empty };

    fn group(s: Summary, rel: str) ?str {
        const dir = std.fs.path.dirname(rel) orelse return null;
        return prefix(dir, s.depth) orelse dir;
    }
};

fn collapsible(a: Allocator, s: Summary, act: plan.Action) !bool {
    return s.kinds.contains(act.kind()) and act.written() == null and act.settings() == null and (try reasons(a, act)).len == 0;
}

pub fn write(a: Allocator, t: Terminal, p: plan.Plan, summary: Summary, look: ?render.Look, list: bool) !void {
    const w = t.writer;
    const Count = struct { parts: []const plan.Kind, n: usize };
    var counts: std.array_hash_map.String(Count) = .empty;

    const Group = struct { n: usize, stat: ?plan.Stat };
    var groups: std.array_hash_map.String(Group) = .empty;
    for (p.actions) |act| {
        if (!try collapsible(a, summary, act)) continue;
        const dir = summary.group(act.rel) orelse continue;
        const gop = try groups.getOrPut(a, try std.fmt.allocPrint(a, "{t} {s}", .{ act.kind(), dir }));
        if (!gop.found_existing) gop.value_ptr.* = .{ .n = 0, .stat = null };
        gop.value_ptr.n += 1;
        if (act.stat()) |st| gop.value_ptr.stat = if (gop.value_ptr.stat) |sum| sum.plus(st) else st;
    }
    var shown: std.array_hash_map.String(void) = .empty;

    var width: usize = 0;
    for (p.actions) |act| width = @max(width, labelLen(parts(act), p.two_way));

    for (p.actions) |act| {
        const ps = parts(act);
        const cgop = try counts.getOrPut(a, try joined(a, ps, p.two_way));
        if (cgop.found_existing) cgop.value_ptr.n += 1 else cgop.value_ptr.* = .{ .parts = ps, .n = 1 };
        if (!list) continue;

        if (try collapsible(a, summary, act)) if (summary.group(act.rel)) |dir| {
            const key = try std.fmt.allocPrint(a, "{t} {s}", .{ act.kind(), dir });
            const g = groups.get(key).?;
            const n = g.n;
            if (n >= summary.min and n > 1) {
                if (shown.contains(key)) continue;
                try shown.put(a, key, {});
                try w.writeAll("  ");
                try kind(t, ps, width, p.two_way);
                try w.print(" {s}/… ", .{dir});
                try t.setColor(.dim);
                try w.print("({d} files)", .{n});
                try t.setColor(.reset);
                if (g.stat) |st| try writeStat(t, st);
                try w.writeAll("\n");
                continue;
            }
        };

        try w.writeAll("  ");
        try kind(t, ps, width, p.two_way);
        const dest: ?str = switch (act.what) {
            .disabled => |d| d.dest,
            .kept => |k| if (k == .disabled) k.disabled else null,
            else => null,
        };
        if (act.old()) |old| {
            try arrow(t, old, dest orelse act.rel);
        } else if (dest) |d| {
            try arrow(t, act.rel, d);
        } else {
            try w.print(" {s}", .{act.rel});
        }
        if (act.stat()) |st| try writeStat(t, st);
        const indent = try indentFor(a, width);
        if (look != null) if (act.settings()) |k| if (k.settings.len > 0) {
            try w.writeAll("\n");
            var inline_look = look.?;
            inline_look.indent = indent;
            for (k.settings) |st| try render.settingRow(a, w, st, inline_look);
            continue;
        };
        const notes = try reasons(a, act);
        if (notes.len == 1) {
            try w.writeAll("  ");
            try writeNote(t, notes[0]);
            try w.writeAll("\n");
        } else {
            try w.writeAll("\n");
            for (notes) |n| {
                try w.writeAll("  ");
                try w.splatByteAll(' ', width + 3);
                try writeNote(t, n);
                try w.writeAll("\n");
            }
        }
        if (act.written()) |wr| try change(a, t, act.rel, wr.before, wr.content, indent, look, p.dumb);
    }

    try w.writeAll("\n ");
    const cs = counts.values();
    std.mem.sort(Count, cs, {}, struct {
        fn lt(_: void, l: Count, r: Count) bool {
            for (l.parts, 0..) |k, i| {
                if (i >= r.parts.len) return false;
                if (k != r.parts[i]) return @backingInt(k) < @backingInt(r.parts[i]);
            }
            return l.parts.len < r.parts.len;
        }
    }.lt);
    for (cs, 0..) |c, i| {
        try w.print("{s} {d} ", .{ if (i > 0) "," else "", c.n });
        try writeLabel(t, c.parts, p.two_way);
    }
    if (cs.len == 0) try w.writeAll(" nothing to do");
    try w.writeAll("\n");
}

pub fn change(a: Allocator, t: Terminal, rel: str, before: str, after: str, indent: str, look: ?render.Look, dumb: bool) !void {
    const fmt = if (dumb) null else formats.forPath(rel);
    const changed = if (fmt) |f| try keyed.changes(a, f, before, after) else null;
    if (changed) |cs| {
        for (cs) |c| {
            if (c.before) |v| try keyLine(a, t, indent, '-', .red, c.key, v);
            if (c.after) |v| try keyLine(a, t, indent, '+', .green, c.key, v);
        }
    } else if (look) |lk| {
        var inline_look = lk;
        inline_look.header = false;
        inline_look.hunk_header = false;
        inline_look.indent = indent;
        try render.delta_diff(a, t.writer, before, after, "", "", inline_look);
    } else {
        try render.unified(a, t, before, after, "", "", .{ .indent = indent, .header = false });
    }
}

pub fn parseKinds(s: str) ?std.EnumSet(plan.Kind) {
    if (std.mem.eql(u8, s, "all")) return .full;
    var set: std.EnumSet(plan.Kind) = .empty;
    if (std.mem.eql(u8, s, "none")) return set;
    var it = std.mem.tokenizeAny(u8, s, ", \t");
    while (it.next()) |tok| {
        var buf: [32]u8 = undefined;
        if (tok.len > buf.len) return null;
        const name = buf[0..tok.len];
        @memcpy(name, tok);
        std.mem.replaceScalar(u8, name, '-', '_');
        set.insert(std.meta.stringToEnum(plan.Kind, name) orelse return null);
    }
    return set;
}

fn writeStat(t: Terminal, st: plan.Stat) !void {
    const counts = [_]struct { u8, usize, Terminal.Color }{
        .{ '+', st.add, .green },
        .{ '-', st.del, .red },
        .{ '~', st.mod, .yellow },
    };
    for (counts) |c| {
        if (c[1] == 0) continue;
        try t.writer.writeAll(" ");
        try t.setColor(c[2]);
        try t.writer.print("{c}{d}", .{ c[0], c[1] });
        try t.setColor(.reset);
    }
}

fn indentFor(a: Allocator, width: usize) !str {
    const indent = try a.alloc(u8, width + 5);
    @memset(indent, ' ');
    return indent;
}

fn keyLine(a: Allocator, t: Terminal, indent: str, mark: u8, c: Terminal.Color, key: str, value: str) !void {
    try t.writer.writeAll(indent);
    try t.setColor(c);
    if (std.mem.indexOfScalar(u8, value, '\n') == null) {
        try t.writer.print("{c}{s}={s}", .{ mark, key, value });
    } else {
        const items = try std.mem.replaceOwned(u8, a, std.mem.trimEnd(u8, value, "\n"), "\n", ", ");
        try t.writer.print("{c}{s}=<{s}>", .{ mark, key, items });
    }
    try t.setColor(.reset);
    try t.writer.writeAll("\n");
}

fn prefix(rel: str, n: usize) ?str {
    var seen: usize = 0;
    for (rel, 0..) |ch, i| {
        if (ch != std.fs.path.sep) continue;
        seen += 1;
        if (seen == n) return rel[0..i];
    }
    return null;
}
