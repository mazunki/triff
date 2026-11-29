const std = @import("std");
const Rgb = @import("tri").theme.Rgb;

// one of the terminal's 16 when the colour names one, truecolor otherwise
pub fn code(buf: []u8, c: Rgb, back: bool) []const u8 {
    if (c.ansi) |n| {
        const first: u8 = if (n < 8) (if (back) 40 else 30) else (if (back) 100 else 90);
        return std.fmt.bufPrint(buf, "\x1b[{d}m", .{first + n % 8}) catch unreachable;
    }
    return std.fmt.bufPrint(buf, "\x1b[{d};2;{d};{d};{d}m", .{ @as(u8, if (back) 48 else 38), c.r, c.g, c.b }) catch unreachable;
}

pub fn fg(w: *std.Io.Writer, c: Rgb) !void {
    var buf: [32]u8 = undefined;
    try w.writeAll(code(&buf, c, false));
}

pub fn bg(w: *std.Io.Writer, c: Rgb) !void {
    var buf: [32]u8 = undefined;
    try w.writeAll(code(&buf, c, true));
}

test "the terminal's own colours, or truecolor" {
    var buf: [32]u8 = undefined;
    try std.testing.expectEqualStrings("\x1b[31m", code(&buf, .{ .ansi = 1 }, false));
    try std.testing.expectEqualStrings("\x1b[102m", code(&buf, .{ .ansi = 10 }, true));
    try std.testing.expectEqualStrings("\x1b[38;2;1;2;3m", code(&buf, .{ .r = 1, .g = 2, .b = 3 }, false));
}
