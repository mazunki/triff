// TODO: move questions.zig and tty.zig to vex
const std = @import("std");
const str = []const u8;
const Allocator = std.mem.Allocator;
const m = @import("tri");
const theme = m.theme;
const Tty = @import("tty.zig").Tty;

const Paint = struct {
    a: Allocator,
    pal: ?theme.Palette,
    out: std.ArrayList(u8) = .empty,

    fn raw(p: *Paint, s: str) !void {
        try p.out.appendSlice(p.a, s);
    }

    fn fg(p: *Paint, c: theme.Rgb, s: str) !void {
        if (p.pal == null) return p.raw(s);
        try p.raw(try std.fmt.allocPrint(p.a, "\x1b[38;2;{d};{d};{d}m{s}\x1b[0m", .{ c.r, c.g, c.b, s }));
    }

    fn chip(p: *Paint, fore: theme.Rgb, back: theme.Rgb, s: str) !void {
        if (p.pal == null) return p.raw(s);
        try p.raw(try std.fmt.allocPrint(p.a, "\x1b[38;2;{d};{d};{d}m\x1b[48;2;{d};{d};{d}m{s}\x1b[0m", .{ fore.r, fore.g, fore.b, back.r, back.g, back.b, s }));
    }

    fn bold(p: *Paint, s: str) !void {
        if (p.pal == null) return p.raw(s);
        try p.raw(try std.fmt.allocPrint(p.a, "\x1b[1m{s}\x1b[0m", .{s}));
    }

    fn choices(p: *Paint, skip: str, default: u8) !str {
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
        try p.fg(pal.comment, "q");
        try p.raw(try std.fmt.allocPrint(p.a, "]uit? ({c}) ", .{default}));
        return p.out.items;
    }
};

pub const Questions = struct {
    a: Allocator,
    tty: Tty,
    palette: ?theme.Palette,

    pub fn open(a: Allocator, palette: ?theme.Palette) ?Questions {
        return .{ .a = a, .tty = Tty.open() orelse return null, .palette = palette };
    }

    pub fn close(q: *Questions) void {
        q.tty.close();
    }

    pub fn decider(q: *Questions) m.apply.Decider {
        return .{ .ptr = q, .vtable = &.{ .begin = begin, .setting = setting, .whole = whole } };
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
        return answer(q.tty.letter(try p.choices(" file", 'o'), "otbsq", 'o'));
    }

    fn whole(ptr: *anyopaque, rel: str, c: m.plan.Conflict) anyerror!m.apply.Answer {
        const q = from(ptr);
        var p: Paint = .{ .a = q.a, .pal = q.palette };
        try p.raw("\n");
        try p.bold(rel);
        try p.raw("  ");
        try p.fg((q.palette orelse theme.palette(.light)).comment, try @import("report.zig").conflictLine(q.a, rel, c));
        try p.raw("\n");
        return answer(q.tty.letter(try p.choices("", 's'), "otbsq", 's'));
    }
};
