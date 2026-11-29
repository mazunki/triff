const std = @import("std");
const str = []const u8;
const Allocator = std.mem.Allocator;
const Terminal = std.Io.Terminal;
const diff = @import("tri").diff;
const text = @import("vex").term;
const chomp = text.chomp;

fn isChange(op: diff.Op) bool {
    return op.tag != .same;
}

pub const Style = struct {
    indent: str = "",
    // the --- and +++ lines
    header: bool = true,
    // the @@ lines
    hunk_header: bool = true,
    context: usize = 3,
};

pub fn unified(a: Allocator, t: Terminal, x: str, y: str, x_label: str, y_label: str, style: Style) !void {
    const w = t.writer;
    const os = try diff.ops(a, x, y);
    const hs = try diff.hunks(a, os, style.context, isChange);
    if (hs.len == 0) return;
    if (style.header) {
        try t.setColor(.bold);
        try w.print("{s}--- {s}\n{s}+++ {s}\n", .{ style.indent, x_label, style.indent, y_label });
        try t.setColor(.reset);
    }
    for (hs, 0..) |h, n| {
        if (style.header and style.hunk_header) {
            var xn: usize = 0;
            var yn: usize = 0;
            for (os[h.lo..h.hi]) |op| {
                if (op.tag != .add) xn += 1;
                if (op.tag != .del) yn += 1;
            }
            try t.setColor(.cyan);
            try w.print("{s}@@ -{d},{d} +{d},{d} @@\n", .{ style.indent, os[h.lo].xi + 1, xn, os[h.lo].yi + 1, yn });
            try t.setColor(.reset);
        } else if (n > 0) {
            try t.setColor(.dim);
            try w.print("{s}…\n", .{style.indent});
            try t.setColor(.reset);
        }
        for (os[h.lo..h.hi]) |op| {
            const mark: u8, const colour: ?Terminal.Color = switch (op.tag) {
                .same => .{ ' ', null },
                .del => .{ '-', .red },
                .add => .{ '+', .green },
            };
            try w.writeAll(style.indent);
            if (colour) |c| try t.setColor(c);
            try w.print("{c}{s}", .{ mark, chomp(op.line) });
            if (colour != null) try t.setColor(.reset);
            try w.writeAll("\n");
            if (op.line.len == 0 or op.line[op.line.len - 1] != '\n') try w.print("{s}\\ no newline at end of file\n", .{style.indent});
        }
    }
}

const Row = struct {
    mark: u8,
    left: ?str,
    right: ?str,
    xi: usize,
    yi: usize,
};

fn isChangedRow(r: Row) bool {
    return r.mark != ' ';
}

fn rows(a: Allocator, os: []const diff.Op) ![]Row {
    var out: std.ArrayList(Row) = .empty;
    for (try diff.runs(a, os)) |run| switch (run) {
        .same => |op| try out.append(a, .{ .mark = ' ', .left = op.line, .right = op.line, .xi = op.xi, .yi = op.yi }),
        .change => |ch| for (0..@max(ch.dels.len, ch.adds.len)) |k| {
            const dels, const adds = .{ ch.dels, ch.adds };
            const l = if (k < dels.len) dels[k].line else null;
            const r = if (k < adds.len) adds[k].line else null;
            const at = if (k < dels.len) dels[k] else adds[k];
            try out.append(a, .{
                .mark = if (l != null and r != null) '|' else if (l != null) '<' else '>',
                .left = l,
                .right = r,
                .xi = at.xi,
                .yi = at.yi,
            });
        },
    };
    return out.toOwnedSlice(a);
}

pub fn sideBySide(a: Allocator, t: Terminal, x: str, y: str, x_label: str, y_label: str, width: usize, context: usize) !void {
    const w = t.writer;
    const rs = try rows(a, try diff.ops(a, x, y));
    const hs = try diff.hunks(a, rs, context, isChangedRow);
    if (hs.len == 0) return;
    const col = @max((width -| 3) / 2, 10);

    try t.setColor(.bold);
    try text.cell(w, x_label, col);
    try w.writeAll("   ");
    try text.cell(w, y_label, col);
    try w.writeAll("\n");
    try t.setColor(.reset);

    for (hs) |h| {
        try t.setColor(.cyan);
        try w.print("@@ {d} {d} @@\n", .{ rs[h.lo].xi + 1, rs[h.lo].yi + 1 });
        try t.setColor(.reset);
        for (rs[h.lo..h.hi]) |r| {
            const lc: ?Terminal.Color, const rc: ?Terminal.Color = switch (r.mark) {
                ' ' => .{ null, null },
                '<' => .{ .red, null },
                '>' => .{ null, .green },
                else => .{ .red, .green },
            };
            if (lc) |c| try t.setColor(c);
            try text.cell(w, if (r.left) |l| chomp(l) else "", col);
            if (lc != null) try t.setColor(.reset);
            if (r.mark != ' ') try t.setColor(.yellow);
            try w.print(" {c} ", .{r.mark});
            if (r.mark != ' ') try t.setColor(.reset);
            if (rc) |c| try t.setColor(c);
            _ = try text.fit(w, if (r.right) |l| chomp(l) else "", col);
            if (rc != null) try t.setColor(.reset);
            try w.writeAll("\n");
        }
    }
}
