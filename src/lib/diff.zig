const std = @import("std");
const str = []const u8;
const Allocator = std.mem.Allocator;

pub fn splitLines(a: Allocator, text: str) ![]const str {
    var out: std.ArrayList(str) = .empty;
    var start: usize = 0;
    for (text, 0..) |c, i| {
        if (c == '\n') {
            try out.append(a, text[start .. i + 1]);
            start = i + 1;
        }
    }
    if (start < text.len) try out.append(a, text[start..]);
    return out.toOwnedSlice(a);
}

fn eql(x: str, y: str) bool {
    return std.mem.eql(u8, x, y);
}

fn linesEql(x: []const str, y: []const str) bool {
    if (x.len != y.len) return false;
    for (x, y) |l, r| if (!eql(l, r)) return false;
    return true;
}

// past this many edits the files are treated as unrelated beyond prefix/suffix
const max_edits = 4096;

pub fn match(a: Allocator, xs: []const str, ys: []const str) ![]?usize {
    const m = try a.alloc(?usize, xs.len);
    @memset(m, null);
    var pre: usize = 0;
    while (pre < xs.len and pre < ys.len and eql(xs[pre], ys[pre])) : (pre += 1) m[pre] = pre;
    var suf: usize = 0;
    while (suf < xs.len - pre and suf < ys.len - pre and eql(xs[xs.len - 1 - suf], ys[ys.len - 1 - suf])) : (suf += 1) {
        m[xs.len - 1 - suf] = ys.len - 1 - suf;
    }
    try myers(a, xs[pre .. xs.len - suf], ys[pre .. ys.len - suf], m[pre .. xs.len - suf], pre);
    return m;
}

fn myers(a: Allocator, xs: []const str, ys: []const str, out: []?usize, y_off: usize) !void {
    const n: isize = @intCast(xs.len);
    const m: isize = @intCast(ys.len);
    if (n == 0 or m == 0) return;
    const limit: isize = @min(n + m, max_edits);

    // trace[d][k + d] = furthest x on diagonal k after d edits
    var trace: std.ArrayList([]isize) = .empty;
    defer {
        for (trace.items) |v| a.free(v);
        trace.deinit(a);
    }

    var d: isize = 0;
    const end_k: isize = found: while (d <= limit) : (d += 1) {
        const cur = try a.alloc(isize, @intCast(2 * d + 1));
        try trace.append(a, cur);
        var k: isize = -d;
        while (k <= d) : (k += 2) {
            var x: isize = if (d == 0) 0 else start: {
                const prev = trace.items[@intCast(d - 1)];
                const at = struct {
                    fn f(p: []isize, pd: isize, kk: isize) isize {
                        return p[@intCast(kk + pd)];
                    }
                }.f;
                if (k == -d or (k != d and at(prev, d - 1, k - 1) < at(prev, d - 1, k + 1))) {
                    break :start at(prev, d - 1, k + 1);
                }
                break :start at(prev, d - 1, k - 1) + 1;
            };
            var y = x - k;
            while (x < n and y < m and eql(xs[@intCast(x)], ys[@intCast(y)])) {
                x += 1;
                y += 1;
            }
            cur[@intCast(k + d)] = x;
            if (x >= n and y >= m) break :found k;
        }
    } else return;

    var k = end_k;
    var x = trace.items[@intCast(d)][@intCast(k + d)];
    var dd = d;
    while (dd > 0) : (dd -= 1) {
        const prev = trace.items[@intCast(dd - 1)];
        const pd = dd - 1;
        const down = k == -dd or (k != dd and prev[@intCast(k - 1 + pd)] < prev[@intCast(k + 1 + pd)]);
        const pk = if (down) k + 1 else k - 1;
        const px = prev[@intCast(pk + pd)];
        const sx = if (down) px else px + 1;
        var i = sx;
        while (i < x) : (i += 1) out[@intCast(i)] = y_off + @as(usize, @intCast(i - k));
        x = px;
        k = pk;
    }
    var i: isize = 0;
    while (i < x) : (i += 1) out[@intCast(i)] = y_off + @as(usize, @intCast(i));
}

pub fn similarity(a: Allocator, x: str, y: str) !f64 {
    const xs = try splitLines(a, x);
    const ys = try splitLines(a, y);
    if (xs.len + ys.len == 0) return 1;
    const m = try match(a, xs, ys);
    var common: usize = 0;
    for (m) |e| {
        if (e != null) common += 1;
    }
    return @as(f64, @floatFromInt(2 * common)) / @as(f64, @floatFromInt(xs.len + ys.len));
}

pub const Merged = struct {
    text: []u8,
    conflicts: usize,
};

pub const Labels = struct {
    ours: str = "ours",
    base: str = "base",
    theirs: str = "theirs",
};

pub fn merge3(a: Allocator, base: str, ours: str, theirs: str, labels: Labels) !Merged {
    const bs = try splitLines(a, base);
    const os = try splitLines(a, ours);
    const ts = try splitLines(a, theirs);
    const mo = try match(a, bs, os);
    const mt = try match(a, bs, ts);

    var out: std.ArrayList(u8) = .empty;
    var conflicts: usize = 0;
    var i: usize = 0;
    var o: usize = 0;
    var t: usize = 0;
    while (true) {
        if (i < bs.len and mo[i] == o and mt[i] == t) {
            try out.appendSlice(a, bs[i]);
            i += 1;
            o += 1;
            t += 1;
            continue;
        }
        var k = i;
        while (k < bs.len and (mo[k] == null or mt[k] == null)) : (k += 1) {}
        const oe = if (k < bs.len) mo[k].? else os.len;
        const te = if (k < bs.len) mt[k].? else ts.len;
        if (i == bs.len and o == os.len and t == ts.len) break;

        const cb, const co, const ct = .{ bs[i..k], os[o..oe], ts[t..te] };
        if (linesEql(cb, co)) {
            try appendLines(a, &out, ct);
        } else if (linesEql(cb, ct) or linesEql(co, ct)) {
            try appendLines(a, &out, co);
        } else {
            conflicts += 1;
            try marker(a, &out, "<<<<<<<", labels.ours);
            try appendTerminated(a, &out, co);
            try marker(a, &out, "|||||||", labels.base);
            try appendTerminated(a, &out, cb);
            try marker(a, &out, "=======", "");
            try appendTerminated(a, &out, ct);
            try marker(a, &out, ">>>>>>>", labels.theirs);
        }
        i, o, t = .{ k, oe, te };
    }
    return .{ .text = try out.toOwnedSlice(a), .conflicts = conflicts };
}

fn appendLines(a: Allocator, out: *std.ArrayList(u8), ls: []const str) !void {
    for (ls) |l| try out.appendSlice(a, l);
}

fn appendTerminated(a: Allocator, out: *std.ArrayList(u8), ls: []const str) !void {
    try appendLines(a, out, ls);
    if (out.items.len > 0 and out.items[out.items.len - 1] != '\n') try out.append(a, '\n');
}

fn marker(a: Allocator, out: *std.ArrayList(u8), m: str, label: str) !void {
    try out.appendSlice(a, m);
    if (label.len > 0) {
        try out.append(a, ' ');
        try out.appendSlice(a, label);
    }
    try out.append(a, '\n');
}

pub const Op = struct {
    pub const Tag = enum { same, del, add };
    tag: Tag,
    line: str,
    xi: usize,
    yi: usize,
};

pub fn ops(a: Allocator, x: str, y: str) ![]Op {
    const xs = try splitLines(a, x);
    const ys = try splitLines(a, y);
    const m = try match(a, xs, ys);
    var out: std.ArrayList(Op) = .empty;
    var j: usize = 0;
    for (xs, 0..) |l, i| {
        if (m[i]) |mj| {
            while (j < mj) : (j += 1) try out.append(a, .{ .tag = .add, .line = ys[j], .xi = i, .yi = j });
            try out.append(a, .{ .tag = .same, .line = l, .xi = i, .yi = j });
            j += 1;
        } else try out.append(a, .{ .tag = .del, .line = l, .xi = i, .yi = j });
    }
    while (j < ys.len) : (j += 1) try out.append(a, .{ .tag = .add, .line = ys[j], .xi = xs.len, .yi = j });
    return out.toOwnedSlice(a);
}

pub const Run = union(enum) {
    same: Op,
    change: struct { dels: []const Op, adds: []const Op },
};

pub fn runs(a: Allocator, os: []const Op) ![]Run {
    var out: std.ArrayList(Run) = .empty;
    var i: usize = 0;
    while (i < os.len) {
        if (os[i].tag == .same) {
            try out.append(a, .{ .same = os[i] });
            i += 1;
            continue;
        }
        const dl = i;
        while (i < os.len and os[i].tag == .del) : (i += 1) {}
        const al = i;
        while (i < os.len and os[i].tag == .add) : (i += 1) {}
        try out.append(a, .{ .change = .{ .dels = os[dl..al], .adds = os[al..i] } });
    }
    return out.toOwnedSlice(a);
}

pub const Hunk = struct { lo: usize, hi: usize };

pub fn hunks(a: Allocator, items: anytype, context: usize, comptime changed: fn (@TypeOf(items[0])) bool) ![]Hunk {
    var out: std.ArrayList(Hunk) = .empty;
    var idx: usize = 0;
    var prev_hi: usize = 0;
    while (idx < items.len) {
        if (!changed(items[idx])) {
            idx += 1;
            continue;
        }
        const lo = @max(idx -| context, prev_hi);
        var last = idx;
        var p = idx + 1;
        // up to 2 * context unchanged lines between changes keeps them one hunk, as in GNU diff
        while (p < items.len and p - last <= 2 * context + 1) : (p += 1) {
            if (changed(items[p])) last = p;
        }
        const hi = @min(last + context + 1, items.len);
        try out.append(a, .{ .lo = lo, .hi = hi });
        prev_hi = hi;
        idx = hi;
    }
    return out.toOwnedSlice(a);
}

test "merge3 takes each side's change" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const r = try merge3(a, "a\nb\nc\nd\ne\n", "a\nB\nc\nd\ne\n", "a\nb\nc\nd\nE\n", .{});
    try std.testing.expectEqual(@as(usize, 0), r.conflicts);
    try std.testing.expectEqualStrings("a\nB\nc\nd\nE\n", r.text);
}

test "merge3 conflicts when both edit the same line" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const r = try merge3(a, "a\nb\nc\n", "a\nX\nc\n", "a\nY\nc\n", .{});
    try std.testing.expectEqual(@as(usize, 1), r.conflicts);
    try std.testing.expectEqualStrings("a\n<<<<<<< ours\nX\n||||||| base\nb\n=======\nY\n>>>>>>> theirs\nc\n", r.text);
}

test "merge3 identical edits are not a conflict" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const r = try merge3(a, "a\nb\n", "a\nc\n", "a\nc\n", .{});
    try std.testing.expectEqual(@as(usize, 0), r.conflicts);
    try std.testing.expectEqualStrings("a\nc\n", r.text);
}

test "match finds the lcs" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const xs = try splitLines(a, "a\nb\nc\na\nb\nb\na\n");
    const ys = try splitLines(a, "c\nb\na\nb\na\nc\n");
    const m = try match(a, xs, ys);
    var n: usize = 0;
    var last: ?usize = null;
    for (m, 0..) |e, i| if (e) |j| {
        try std.testing.expectEqualStrings(xs[i], ys[j]);
        if (last) |l| try std.testing.expect(j > l);
        last = j;
        n += 1;
    };
    try std.testing.expectEqual(@as(usize, 4), n);
}
