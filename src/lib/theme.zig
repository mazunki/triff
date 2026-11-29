const std = @import("std");
const str = []const u8;

pub const Theme = enum { light, dark, terminal };

// `ansi`: one of the terminal's own 16 colours instead, so its colour scheme decides
pub const Rgb = struct { r: u8 = 0, g: u8 = 0, b: u8 = 0, ansi: ?u8 = null };

pub const Palette = struct {
    minus_bg: Rgb,
    minus_emph: Rgb,
    plus_bg: Rgb,
    plus_emph: Rgb,
    theirs_bg: Rgb,
    theirs_emph: Rgb,
    muted_bg: Rgb,
    comment: Rgb,
    key: Rgb,
    value: Rgb,
    frame: Rgb,
    warn: Rgb,
    separator: Rgb,
    number: Rgb,
    minus_number: Rgb,
    plus_number: Rgb,
    // text on a tinted row in the terminal's default colour: its red and green don't suit every hue
    plain_rows: bool = false,
};

fn ansi(n: u8) Rgb {
    return .{ .ansi = n };
}

fn hex(comptime s: str) Rgb {
    return .{
        .r = std.fmt.parseInt(u8, s[1..3], 16) catch unreachable,
        .g = std.fmt.parseInt(u8, s[3..5], 16) catch unreachable,
        .b = std.fmt.parseInt(u8, s[5..7], 16) catch unreachable,
    };
}

pub fn palette(t: Theme) Palette {
    return switch (t) {
        // delta's defaults for the diff colours
        .light => .{
            .minus_bg = hex("#ffe0e0"),
            .minus_emph = hex("#ffc0c0"),
            .plus_bg = hex("#d0ffd0"),
            .plus_emph = hex("#a0efa0"),
            .theirs_bg = hex("#dde8ff"),
            .theirs_emph = hex("#b4cbff"),
            .muted_bg = hex("#ececec"),
            .comment = hex("#8c8c8c"),
            .key = hex("#a3305a"),
            .value = hex("#2a4d9c"),
            .frame = hex("#3f6ee8"),
            .warn = hex("#b07800"),
            .separator = hex("#3f6ee8"),
            .number = hex("#9a9a9a"),
            .minus_number = hex("#c0392b"),
            .plus_number = hex("#2e8b57"),
        },
        .dark => .{
            .minus_bg = hex("#3f0001"),
            .minus_emph = hex("#901011"),
            .plus_bg = hex("#002800"),
            .plus_emph = hex("#006000"),
            .theirs_bg = hex("#0b2a4a"),
            .theirs_emph = hex("#1d4a80"),
            .muted_bg = hex("#2c2c2c"),
            .comment = hex("#7f848e"),
            .key = hex("#e5a0c0"),
            .value = hex("#8fb4ef"),
            .frame = hex("#6b8ef0"),
            .warn = hex("#e5c07b"),
            .separator = hex("#6b8ef0"),
            .number = hex("#6b6b6b"),
            .minus_number = hex("#e06c75"),
            .plus_number = hex("#98c379"),
        },
        .terminal => .{
            .minus_bg = ansi(1),
            .minus_emph = ansi(9),
            .plus_bg = ansi(2),
            .plus_emph = ansi(10),
            .theirs_bg = ansi(4),
            .theirs_emph = ansi(12),
            .muted_bg = ansi(8),
            .comment = ansi(8),
            .key = ansi(5),
            .value = ansi(6),
            .frame = ansi(4),
            .warn = ansi(3),
            .separator = ansi(4),
            .number = ansi(8),
            .minus_number = ansi(1),
            .plus_number = ansi(2),
            .plain_rows = true,
        },
    };
}
