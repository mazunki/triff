const std = @import("std");
const str = []const u8;
const Allocator = std.mem.Allocator;
const keyed = @import("tri").formats.keyed;
const text = @import("vex").term;
const Look = @import("delta.zig").Look;
const Rgb = @import("tri").theme.Rgb;
const fg = @import("../colour.zig").fg;
const bg = @import("../colour.zig").bg;
const cols = text.cols;
const reset = text.reset;

fn flat(a: Allocator, v: ?str) !str {
    const s = v orelse return "–";
    if (s.len == 0) return "\"\"";
    if (std.mem.indexOfScalar(u8, s, '\n') == null) return s;
    const items = try std.mem.replaceOwned(u8, a, std.mem.trimEnd(u8, s, "\n"), "\n", ", ");
    return std.fmt.allocPrint(a, "<{s}>", .{items});
}

fn window(a: Allocator, s: str, pre: usize, suf: usize, limit: usize) !str {
    const ctx = 12;
    var start = @min(pre, s.len) -| ctx;
    var end = @max(start, s.len -| (@min(suf, s.len) -| ctx));
    while (start > 0 and start < s.len and s[start] & 0xc0 == 0x80) start -= 1;
    while (end < s.len and s[end] & 0xc0 == 0x80) end += 1;
    var body = s[start..end];
    if (cols(body) + 2 > limit) {
        var n: usize = 0;
        var i: usize = 0;
        while (i < body.len and n + 3 < limit) : (n += 1) {
            i += std.unicode.utf8ByteSequenceLength(body[i]) catch 1;
        }
        body = body[0..@min(i, body.len)];
        end = start + body.len;
    }
    return std.mem.concat(a, u8, &.{ if (start > 0) "…" else "", body, if (end < s.len) "…" else "" });
}

fn box(w: *std.Io.Writer, v: str, fore: Rgb, back: ?Rgb, struck: bool) !usize {
    if (back) |b| try bg(w, b) else try w.writeAll(text.default_bg);
    try fg(w, fore);
    if (struck) try w.writeAll(text.strike);
    try w.writeAll(v);
    try w.writeAll(text.strike_off);
    return cols(v);
}

pub fn settingRow(a: Allocator, w: *std.Io.Writer, s: keyed.Setting, look: Look) !void {
    const pal = look.palette;
    const Side = enum { base, ours, theirs };
    const source: ?Side = if (s.merged == null) null else if (keyed.eqlOpt(s.merged, s.ours)) .ours else .theirs;
    const emph: Rgb = if (source == null) pal.minus_emph else if (source == .theirs) pal.theirs_emph else pal.plus_emph;
    const row: ?Rgb = if (source == null)
        pal.minus_bg
    else if (s.base == null and s.theirs == null)
        pal.plus_bg
    else if (s.base == null and s.ours == null)
        pal.theirs_bg
    else
        null;

    try w.writeAll(look.indent);
    if (row) |r| try bg(w, r);
    try fg(w, if (s.conflict) pal.warn else pal.key);
    try w.writeAll(s.key);
    try fg(w, pal.comment);
    try w.writeAll("=");
    var used = cols(s.key) + 1;

    const Shown = struct { text: str, fore: Rgb, back: ?Rgb, struck: bool };
    var shown: std.ArrayList(Shown) = .empty;
    for ([_]Side{ .base, .ours, .theirs }) |side| {
        const v = switch (side) {
            .base => s.base,
            .ours => s.ours,
            .theirs => s.theirs,
        } orelse continue;
        if (source != side) {
            if (!look.all_values) {
                if (v.len == 0) continue;
                if (side != .base and keyed.eqlOpt(v, s.base)) continue;
                if (side == .theirs and keyed.eqlOpt(v, s.ours)) continue;
            }
        }
        const value = if (v.len == 0) look.empty else try flat(a, v);
        try shown.append(a, if (source == side)
            .{ .text = value, .fore = pal.value, .back = emph, .struck = false }
        else if (side == .ours and source == null)
            .{ .text = value, .fore = pal.value, .back = emph, .struck = true }
        else if (side == .base)
            .{ .text = value, .fore = pal.minus_number, .back = row, .struck = true }
        else if (keyed.eqlOpt(v, s.base) or (side == .theirs and keyed.eqlOpt(v, s.ours)))
            .{ .text = value, .fore = pal.comment, .back = row, .struck = true }
        else if (side == .ours)
            .{ .text = value, .fore = pal.plus_number, .back = row, .struck = true }
        else
            .{ .text = value, .fore = pal.frame, .back = row, .struck = true });
    }

    const room = (look.width -| cols(look.indent)) -| used;
    const share = @max(24, room / @max(1, shown.items.len));
    var pre: usize = std.math.maxInt(usize);
    var suf: usize = std.math.maxInt(usize);
    if (shown.items.len > 1) for (shown.items[1..]) |sh| {
        const first = shown.items[0].text;
        var p: usize = 0;
        while (p < first.len and p < sh.text.len and first[p] == sh.text[p]) : (p += 1) {}
        var q: usize = 0;
        while (q < first.len - p and q < sh.text.len - p and first[first.len - 1 - q] == sh.text[sh.text.len - 1 - q]) : (q += 1) {}
        pre = @min(pre, p);
        suf = @min(suf, q);
    };
    if (shown.items.len < 2) {
        pre = 0;
        suf = 0;
    }
    for (shown.items, 0..) |sh, i| {
        if (i > 0 and look.separator.len > 0) {
            if (row) |r| try bg(w, r) else try w.writeAll(text.default_bg);
            try w.writeAll(look.separator);
            used += cols(look.separator);
        }
        var shown_text = sh.text;
        if (cols(shown_text) > share) shown_text = try window(a, shown_text, pre, suf, share);
        used += try box(w, shown_text, sh.fore, sh.back, sh.struck);
    }
    if (row) |r| {
        // the colour runs to the edge without characters that would wrap on a resize
        try bg(w, r);
        try w.writeAll("\x1b[K");
    }
    try w.writeAll(reset ++ "\n");
}
