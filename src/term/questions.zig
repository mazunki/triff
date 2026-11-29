// TODO: move questions.zig and tty.zig to vex
const std = @import("std");
const str = []const u8;
const Allocator = std.mem.Allocator;
const m = @import("tri");
const theme = m.theme;
const Tty = @import("tty.zig").Tty;
const render = @import("render.zig");
const report = @import("report.zig");
const colour = @import("colour.zig");

const Paint = struct {
    a: Allocator,
    pal: ?theme.Palette,
    out: std.ArrayList(u8) = .empty,

    fn raw(p: *Paint, s: str) !void {
        try p.out.appendSlice(p.a, s);
    }

    fn fg(p: *Paint, c: theme.Rgb, s: str) !void {
        if (p.pal == null) return p.raw(s);
        var buf: [32]u8 = undefined;
        try p.raw(try std.fmt.allocPrint(p.a, "{s}{s}\x1b[0m", .{ colour.code(&buf, c, false), s }));
    }

    fn chip(p: *Paint, fore: theme.Rgb, back: theme.Rgb, s: str) !void {
        if (p.pal == null) return p.raw(s);
        var f: [32]u8 = undefined;
        var b: [32]u8 = undefined;
        try p.raw(try std.fmt.allocPrint(p.a, "{s}{s}{s}\x1b[0m", .{ colour.code(&f, fore, false), colour.code(&b, back, true), s }));
    }

    fn bold(p: *Paint, s: str) !void {
        if (p.pal == null) return p.raw(s);
        try p.raw(try std.fmt.allocPrint(p.a, "\x1b[1m{s}\x1b[0m", .{s}));
    }

    fn choices(p: *Paint, skip: str, default: u8, expand: bool) !str {
        const pal = p.pal orelse theme.palette(.light);
        try p.raw("  keep [");
        try p.fg(pal.plus_number, "o");
        try p.raw("]urs, take [");
        try p.fg(pal.frame, "t");
        try p.raw("]heirs, back to [");
        try p.fg(pal.minus_number, "b");
        try p.raw("]ase, [");
        try p.fg(pal.comment, "s");
        try p.raw(try std.fmt.allocPrint(p.a, "]kip{s}, [", .{skip}));
        if (expand) {
            try p.fg(pal.comment, "e");
            try p.raw("]xpand, [");
        }
        try p.fg(pal.comment, "q");
        try p.raw(try std.fmt.allocPrint(p.a, "]uit? ({c}) ", .{default}));
        return p.out.items;
    }
};

pub const Questions = struct {
    a: Allocator,
    tty: Tty,
    palette: ?theme.Palette,
    look: ?render.Look,
    every: bool = false,
    dumb: bool = false,

    pub fn open(a: Allocator, look: ?render.Look, every: bool) ?Questions {
        const palette = if (look) |l| l.palette else null;
        return .{ .a = a, .tty = Tty.open() orelse return null, .palette = palette, .look = look, .every = every };
    }

    pub fn close(q: *Questions) void {
        q.tty.close();
    }

    pub fn decider(q: *Questions) m.apply.Decider {
        return .{ .ptr = q, .vtable = &.{ .begin = begin, .setting = setting, .whole = whole, .change = change, .every = asksEvery } };
    }

    fn from(ptr: *anyopaque) *Questions {
        return @ptrCast(@alignCast(ptr));
    }

    fn answer(ch: u8) m.apply.Answer {
        return switch (ch) {
            'o' => .ours,
            't' => .theirs,
            'b' => .base,
            'q' => .quit,
            else => .skip,
        };
    }

    fn asksEvery(ptr: *anyopaque) bool {
        return from(ptr).every;
    }

    fn begin(ptr: *anyopaque, rel: str) anyerror!void {
        const q = from(ptr);
        var head: Paint = .{ .a = q.a, .pal = q.palette };
        try head.raw("\n");
        try head.bold(rel);
        try head.raw("\n");
        q.tty.write(head.out.items);
    }

    fn setting(ptr: *anyopaque, _: str, st: m.formats.keyed.Setting) anyerror!m.apply.Answer {
        const q = from(ptr);
        var p: Paint = .{ .a = q.a, .pal = q.palette };
        const pal = q.palette orelse theme.palette(.light);
        try p.raw("  ");
        try p.fg(pal.warn, st.key);
        const rows = [_]struct { str, theme.Rgb, theme.Rgb, ?str }{
            .{ "base  ", pal.minus_number, pal.minus_bg, st.base },
            .{ "ours  ", pal.plus_number, pal.plus_bg, st.ours },
            .{ "theirs", pal.frame, pal.theirs_bg, st.theirs },
        };
        for (rows) |row| {
            try p.raw("\n    ");
            try p.fg(row[1], row[0]);
            try p.raw(" ");
            try p.chip(pal.value, row[2], row[3] orelse "");
        }
        try p.raw("\n");
        // conflicts default to ours, changes only theirs made to theirs
        const default: u8 = if (st.conflict) 'o' else 't';
        return answer(q.tty.letter(try p.choices(" file", default, false), "otbsq", default));
    }

    fn change(ptr: *anyopaque, act: m.plan.Action, c: m.apply.Change) anyerror!m.apply.Answer {
        const q = from(ptr);
        if (!q.every) return .theirs;
        const pal = q.palette orelse theme.palette(.light);
        var head: Paint = .{ .a = q.a, .pal = q.palette };
        try head.raw("\n");
        try head.bold(try report.actionLine(q.a, act));
        try head.raw("\n");
        try q.counts(&head, act.rel, c);
        q.tty.write(head.out.items);

        var p: Paint = .{ .a = q.a, .pal = q.palette };
        try p.raw("  take [");
        try p.fg(pal.frame, "t");
        try p.raw("]heirs' change, keep [");
        try p.fg(pal.plus_number, "o");
        try p.raw("]urs, [");
        try p.fg(pal.comment, "e");
        try p.raw("]xpand, [");
        try p.fg(pal.comment, "q");
        try p.raw("]uit? (t) ");
        while (true) {
            const ch = q.tty.letter(p.out.items, "toeq", 't');
            if (ch != 'e') return answer(ch);
            q.tty.write(try q.shown(act.rel, c.ours, c.after));
        }
    }

    // ours and theirs counted against base, or theirs against ours without one
    fn counts(q: *Questions, p: *Paint, rel: str, c: m.apply.Change) !void {
        if (c.base == null and c.ours == null and c.theirs == null) return;
        const pal = q.palette orelse theme.palette(.light);
        const against = c.base orelse c.ours;
        const rows = [_]struct { str, theme.Rgb, ?str, bool }{
            .{ "base  ", pal.minus_number, c.base, false },
            .{ "ours  ", pal.plus_number, c.ours, c.base != null },
            .{ "theirs", pal.frame, c.theirs, true },
        };
        for (rows) |row| {
            try p.raw("    ");
            try p.fg(row[1], row[0]);
            try p.raw("  ");
            const text = row[2] orelse {
                try p.fg(pal.comment, "-");
                try p.raw("\n");
                continue;
            };
            if (!m.tree.isText(text)) {
                try p.fg(pal.comment, try std.fmt.allocPrint(q.a, "binary, {d} bytes", .{text.len}));
            } else if (!row[3] or (against != null and !m.tree.isText(against.?))) {
                const n = lines(text);
                try p.fg(pal.comment, try std.fmt.allocPrint(q.a, "{d} line{s}", .{ n, if (n == 1) "" else "s" }));
            } else {
                const st = try m.plan.statBetween(q.a, rel, against orelse "", text, q.dumb);
                if (st.add == 0 and st.del == 0 and st.mod == 0) try p.fg(pal.comment, "unchanged");
                const marks = [_]struct { u8, usize, theme.Rgb }{
                    .{ '+', st.add, pal.plus_number },
                    .{ '-', st.del, pal.minus_number },
                    .{ '~', st.mod, pal.warn },
                };
                var first = true;
                for (marks) |mk| {
                    if (mk[1] == 0) continue;
                    if (!first) try p.raw(" ");
                    first = false;
                    try p.fg(mk[2], try std.fmt.allocPrint(q.a, "{c}{d}", .{ mk[0], mk[1] }));
                }
            }
            try p.raw("\n");
        }
    }

    fn lines(text: str) usize {
        if (text.len == 0) return 0;
        return std.mem.count(u8, text, "\n") + @intFromBool(text[text.len - 1] != '\n');
    }

    fn shown(q: *Questions, rel: str, before: ?str, after: ?str) !str {
        const b = before orelse "";
        const af = after orelse "";
        if (!m.tree.isText(b) or !m.tree.isText(af)) return "    binary\n";
        var out: std.Io.Writer.Allocating = .init(q.a);
        const t: std.Io.Terminal = .{ .writer = &out.writer, .mode = if (q.look != null) .escape_codes else .no_color };
        try report.change(q.a, t, rel, b, af, "    ", q.look, q.dumb);
        return out.written();
    }

    fn whole(ptr: *anyopaque, rel: str, c: m.plan.Conflict, sides: m.apply.Change) anyerror!m.apply.Answer {
        const q = from(ptr);
        var head: Paint = .{ .a = q.a, .pal = q.palette };
        try head.raw("\n");
        try head.bold(rel);
        try head.raw("  ");
        try head.fg((q.palette orelse theme.palette(.light)).comment, switch (c.cause) {
            .binary => "both changed, binary",
            .text => |t| try std.fmt.allocPrint(q.a, "{d} conflicting change{s}", .{ t.count, if (t.count == 1) "" else "s" }),
            .keyed => |k| try std.fmt.allocPrint(q.a, "{d} setting{s} both changed", .{ k.count, if (k.count == 1) "" else "s" }),
        });
        try head.raw("\n");
        try q.counts(&head, rel, sides);
        q.tty.write(head.out.items);

        var p: Paint = .{ .a = q.a, .pal = q.palette };
        const prompt = try p.choices("", 's', true);
        while (true) {
            const ch = q.tty.letter(prompt, "otbseq", 's');
            if (ch != 'e') return answer(ch);
            q.tty.write(try q.shown(rel, sides.ours, sides.theirs));
        }
    }
};
