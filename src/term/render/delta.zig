const std = @import("std");
const str = []const u8;
const Allocator = std.mem.Allocator;
const diff = @import("tri").diff;
const theme = @import("tri").theme;
const text = @import("vex").term;
const Rgb = theme.Rgb;
const fg = @import("../colour.zig").fg;
const bg = @import("../colour.zig").bg;
const cols = text.cols;
const reset = text.reset;

pub const Look = struct {
    palette: theme.Palette,
    width: usize,
    header: bool = true,
    line_numbers: bool = true,
    hunk_header: bool = true,
    indent: str = "",
    all_values: bool = false,
    empty: str = "\u{2009}",
    separator: str = "\u{2009}",
    context: usize = 3,
};

const gutter = 10;

const Row = struct {
    tag: diff.Op.Tag,
    text: str,
    xn: usize,
    yn: usize,
    emph: ?[2]usize = null,
};

fn isChanged(r: Row) bool {
    return r.tag != .same;
}

fn rows(a: Allocator, os: []const diff.Op) ![]Row {
    var out: std.ArrayList(Row) = .empty;
    for (try diff.runs(a, os)) |run| switch (run) {
        .same => |op| try out.append(a, .{ .tag = .same, .text = try text.expandTabs(a, op.line, 4), .xn = op.xi + 1, .yn = op.yi + 1 }),
        .change => |ch| {
            const first = out.items.len;
            for (ch.dels) |op| try out.append(a, .{ .tag = .del, .text = try text.expandTabs(a, op.line, 4), .xn = op.xi + 1, .yn = 0 });
            const mid = out.items.len;
            for (ch.adds) |op| try out.append(a, .{ .tag = .add, .text = try text.expandTabs(a, op.line, 4), .xn = 0, .yn = op.yi + 1 });
            for (0..@min(ch.dels.len, ch.adds.len)) |k| emphasise(&out.items[first + k], &out.items[mid + k]);
        },
    };
    return out.toOwnedSlice(a);
}

fn emphasise(d: *Row, p: *Row) void {
    const x, const y = .{ d.text, p.text };
    var pre: usize = 0;
    while (pre < x.len and pre < y.len and x[pre] == y[pre]) : (pre += 1) {}
    var suf: usize = 0;
    while (suf < x.len - pre and suf < y.len - pre and x[x.len - 1 - suf] == y[y.len - 1 - suf]) : (suf += 1) {}
    while (pre > 0 and pre < x.len and x[pre] & 0xc0 == 0x80) pre -= 1;
    if (pre + suf == 0) return;
    d.emph = .{ pre, x.len - suf };
    p.emph = .{ pre, y.len - suf };
}

const Class = enum { plain, comment, key, value };

fn classes(a: Allocator, line_text: str) ![]Class {
    const cs = try a.alloc(Class, line_text.len);
    @memset(cs, .plain);
    const s = std.mem.trimStart(u8, line_text, " ");
    const lead = line_text.len - s.len;
    if (s.len > 0 and (s[0] == '#' or s[0] == ';' or std.mem.startsWith(u8, s, "//"))) {
        @memset(cs[lead..], .comment);
    } else if (std.mem.indexOfScalar(u8, s, '=')) |eq| {
        @memset(cs[lead .. lead + eq], .key);
        @memset(cs[lead + eq + 1 ..], .value);
    } else if (std.mem.endsWith(u8, s, "{") or std.mem.endsWith(u8, s, "<") or (s.len > 0 and s[0] == '[')) {
        @memset(cs[lead..], .key);
    }
    return cs;
}

fn enclosing(xs: []const str, at: usize) ?str {
    if (at >= xs.len) return null;
    const indentOf = struct {
        fn f(l: str) usize {
            return l.len - std.mem.trimStart(u8, l, " \t").len;
        }
    }.f;
    const own = indentOf(xs[at]);
    var i = at;
    while (i > 0) {
        i -= 1;
        const l = std.mem.trim(u8, xs[i], " \t\r\n");
        if (l.len == 0 or l[0] == '#' or l[0] == ';') continue;
        if (indentOf(xs[i]) < own) return l;
    }
    return null;
}

pub fn write(a: Allocator, w: *std.Io.Writer, x: str, y: str, x_label: str, y_label: str, look: Look) !void {
    const pal = look.palette;
    const rs = try rows(a, try diff.ops(a, x, y));
    const hs = try diff.hunks(a, rs, look.context, isChanged);
    if (hs.len == 0) return;
    const xs = try diff.splitLines(a, x);
    const usable = look.width -| cols(look.indent);

    if (look.header) {
        try w.writeAll(look.indent);
        try fg(w, pal.frame);
        try w.print("Δ {s} ⟶  {s}" ++ reset ++ "\n", .{ x_label, y_label });
        // pagers drop colour at line ends
        try w.writeAll(look.indent);
        try fg(w, pal.frame);
        for (0..usable) |_| try w.writeAll("─");
        try w.writeAll(reset ++ "\n\n");
    }

    for (hs, 0..) |h, n| {
        // without line numbers only a section is worth a box
        const boxed = look.hunk_header and (look.line_numbers or section(xs, rs, h) != null);
        if (boxed) {
            const where = section(xs, rs, h) orelse "";
            const label = if (look.line_numbers)
                try std.fmt.allocPrint(a, "• {d}: {s}", .{ rs[h.lo].yn + @intFromBool(rs[h.lo].yn == 0), where })
            else
                try std.fmt.allocPrint(a, "• {s}", .{where});
            const len = cols(label) + 1;
            if (n > 0) try w.writeAll("\n");
            try w.writeAll(look.indent);
            try fg(w, pal.frame);
            for (0..len) |_| try w.writeAll("─");
            try w.writeAll("┐" ++ reset ++ "\n");
            try w.writeAll(look.indent);
            try fg(w, pal.frame);
            try w.print("{s} │" ++ reset ++ "\n", .{label});
            try w.writeAll(look.indent);
            try fg(w, pal.frame);
            for (0..len) |_| try w.writeAll("─");
            try w.writeAll("┘" ++ reset ++ "\n");
        } else if (n > 0) {
            try fg(w, pal.frame);
            try w.print("{s}⋯" ++ reset ++ "\n", .{look.indent});
        }
        for (rs[h.lo..h.hi]) |r| try line(a, w, r, look, usable);
    }
}

fn section(xs: []const str, rs: []const Row, h: diff.Hunk) ?str {
    const first = for (rs[h.lo..h.hi]) |r| {
        if (r.tag != .same) break r;
    } else rs[h.lo];
    if (first.tag != .add) return enclosing(xs, first.xn -| 1);
    // an added line sits after the last kept or removed line before it
    var k = h.lo;
    var last: usize = 0;
    while (k < h.hi and rs[k].tag != .add) : (k += 1) last = rs[k].xn;
    return enclosing(xs, last);
}

fn line(a: Allocator, w: *std.Io.Writer, r: Row, look: Look, usable: usize) !void {
    const pal = look.palette;
    try w.writeAll(look.indent);
    var room = usable;
    if (look.line_numbers) {
        try fg(w, if (r.tag == .del) pal.minus_number else pal.number);
        if (r.tag == .add) try w.writeAll("    ") else try w.print("{d: >4}", .{r.xn});
        try fg(w, pal.separator);
        try w.writeAll("⋮");
        try fg(w, if (r.tag == .add) pal.plus_number else pal.number);
        if (r.tag == .del) try w.writeAll("    ") else try w.print("{d: >4}", .{r.yn});
        try fg(w, pal.separator);
        try w.writeAll("│" ++ reset);
        room -|= gutter;
    }

    const base: ?Rgb, const strong: ?Rgb = switch (r.tag) {
        .same => .{ null, null },
        .del => .{ pal.minus_bg, pal.minus_emph },
        .add => .{ pal.plus_bg, pal.plus_emph },
    };
    const cs = try classes(a, r.text);
    var used: usize = 0;
    var prev: ?struct { Class, bool } = null;
    if (base) |c| try bg(w, c);
    try w.writeAll(" ");
    used += 1;
    var i: usize = 0;
    while (i < r.text.len and used < room) {
        const emph = if (r.emph) |e| i >= e[0] and i < e[1] else false;
        const now: struct { Class, bool } = .{ cs[i], emph };
        if (prev == null or prev.?[0] != now[0] or prev.?[1] != now[1]) {
            if (base != null and pal.plain_rows) try w.writeAll(text.default_fg) else switch (now[0]) {
                .plain => try w.writeAll(text.default_fg),
                .comment => try fg(w, pal.comment),
                .key => try fg(w, pal.key),
                .value => try fg(w, pal.value),
            }
            if (base) |c| try bg(w, if (emph) strong.? else c);
            prev = now;
        }
        const len = std.unicode.utf8ByteSequenceLength(r.text[i]) catch 1;
        const end = @min(i + len, r.text.len);
        try w.writeAll(r.text[i..end]);
        used += 1;
        i = end;
    }
    if (base) |c| {
        try bg(w, c);
        try w.writeAll("\x1b[K"); // resets bg towards EOL on resize
    }
    try w.writeAll(reset ++ "\n");
}
