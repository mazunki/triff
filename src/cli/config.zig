const std = @import("std");
const str = []const u8;
const Io = std.Io;
const Allocator = std.mem.Allocator;
const xdg = @import("vex").xdg;
const Rgb = @import("tri").theme.Rgb;

pub const Style = enum { delta, unified };
pub const ThemeChoice = enum { auto, light, dark, terminal };

pub const Colours = struct {
    minus_bg: ?Rgb = null,
    minus_emph: ?Rgb = null,
    plus_bg: ?Rgb = null,
    plus_emph: ?Rgb = null,
    frame: ?Rgb = null,
    separator: ?Rgb = null,
    number: ?Rgb = null,
    minus_number: ?Rgb = null,
    plus_number: ?Rgb = null,
};

pub const Settings = struct {
    style: Style = .delta,
    theme: ThemeChoice = .auto,
    header: bool = true,
    line_numbers: bool = false,
    hunk_header: bool = true,
    side_by_side: bool = false,
    colours: Colours = .{},
    summarize: ?str = null,
    summarize_min: ?usize = null,
    summarize_depth: ?usize = null,
    all_values: ?bool = null,
    empty: ?str = null,
    separator: ?str = null,
    prefer: ?str = null,
    ask: ?str = null,
    write: ?str = null,
    label: ?str = null,
    context: ?usize = null,
    plain: ?bool = null,
    orig_file: ?bool = null,
    orig_suffix: ?str = null,
    update_orig: ?bool = null,
    backup: ?str = null,
};

const Entry = struct {
    section: str,
    key: str,
    value: str,
};

pub const Files = struct {
    git: [2]?str,
    own: ?str,
};

pub fn files(a: Allocator, env: *const std.process.Environ.Map) !Files {
    return .{
        .git = .{
            xdg.App.configPath(.{ .name = "git" }, a, env, &.{"config"}) catch null,
            if (env.get("HOME")) |h| try std.fs.path.join(a, &.{ h, ".gitconfig" }) else null,
        },
        .own = xdg.App.configPath(.{ .name = "tri" }, a, env, &.{"config"}) catch null,
    };
}

pub fn load(io: Io, a: Allocator, env: *const std.process.Environ.Map) !Settings {
    const fs = try files(a, env);
    var git: std.ArrayList(Entry) = .empty;
    for (fs.git) |p| if (p) |path| try readInto(io, a, path, &git);

    var own: std.ArrayList(Entry) = .empty;
    if (fs.own) |path| try readInto(io, a, path, &own);

    var s: Settings = .{};
    // features first, the main section on top of them
    const all = [_][]const Entry{ git.items, own.items };
    var features: str = "";
    for (all) |es| for (es) |e| if (std.mem.eql(u8, e.section, "delta") and std.mem.eql(u8, e.key, "features")) {
        features = e.value;
    };
    var fit = std.mem.tokenizeAny(u8, features, " \t");
    while (fit.next()) |f| {
        const want = try std.fmt.allocPrint(a, "delta.{s}", .{f});
        for (all) |es| for (es) |e| if (std.mem.eql(u8, e.section, want)) apply(&s, e);
    }
    for (all) |es| for (es) |e| if (std.mem.eql(u8, e.section, "delta")) apply(&s, e);
    for (own.items) |e| if (std.mem.eql(u8, e.section, "tri")) {
        const k = e.key;
        if (std.mem.eql(u8, k, "style")) s.style = std.meta.stringToEnum(Style, e.value) orelse s.style;
        // auto leaves delta's light or dark be
        if (std.mem.eql(u8, k, "theme")) switch (std.meta.stringToEnum(ThemeChoice, e.value) orelse .auto) {
            .auto => {},
            else => |t| s.theme = t,
        };
        if (std.mem.eql(u8, k, "summarize")) s.summarize = e.value;
        if (std.mem.eql(u8, k, "summarize-min")) s.summarize_min = std.fmt.parseInt(usize, e.value, 10) catch s.summarize_min;
        if (std.mem.eql(u8, k, "summarize-depth")) s.summarize_depth = std.fmt.parseInt(usize, e.value, 10) catch s.summarize_depth;
        if (std.mem.eql(u8, k, "all-values")) s.all_values = boolean(e.value) orelse s.all_values;
        if (std.mem.eql(u8, k, "empty")) s.empty = e.value;
        if (std.mem.eql(u8, k, "separator")) s.separator = e.value;
        if (std.mem.eql(u8, k, "prefer")) s.prefer = e.value;
        if (std.mem.eql(u8, k, "ask")) s.ask = e.value;
        if (std.mem.eql(u8, k, "write")) s.write = e.value;
        if (std.mem.eql(u8, k, "label")) s.label = e.value;
        if (std.mem.eql(u8, k, "context")) s.context = std.fmt.parseInt(usize, e.value, 10) catch s.context;
        if (std.mem.eql(u8, k, "plain")) s.plain = boolean(e.value) orelse s.plain;
        if (std.mem.eql(u8, k, "orig-file")) s.orig_file = boolean(e.value) orelse s.orig_file;
        if (std.mem.eql(u8, k, "orig-suffix")) s.orig_suffix = e.value;
        if (std.mem.eql(u8, k, "update-orig")) s.update_orig = boolean(e.value) orelse s.update_orig;
        if (std.mem.eql(u8, k, "backup")) s.backup = e.value;
    };
    return s;
}

fn readInto(io: Io, a: Allocator, path: str, out: *std.ArrayList(Entry)) !void {
    const text = Io.Dir.cwd().readFileAlloc(io, path, a, .unlimited) catch |err| switch (err) {
        error.FileNotFound, error.NotDir, error.AccessDenied => return,
        else => return err,
    };
    try parse(a, text, out);
}

fn parse(a: Allocator, text: str, out: *std.ArrayList(Entry)) !void {
    var section: str = "";
    var it = std.mem.splitScalar(u8, text, '\n');
    while (it.next()) |raw| {
        const l = std.mem.trim(u8, raw, " \t\r");
        if (l.len == 0 or l[0] == '#' or l[0] == ';') continue;
        if (l[0] == '[') {
            const close = std.mem.indexOfScalar(u8, l, ']') orelse continue;
            const inner = std.mem.trim(u8, l[1..close], " \t");
            if (std.mem.indexOfScalar(u8, inner, '"')) |q| {
                const name = std.mem.trim(u8, inner[0..q], " \t");
                const sub = std.mem.trim(u8, inner[q..], "\" \t");
                section = try std.fmt.allocPrint(a, "{s}.{s}", .{ try lower(a, name), sub });
            } else section = try lower(a, inner);
            continue;
        }
        const eq = std.mem.indexOfScalar(u8, l, '=');
        const key = try lower(a, std.mem.trim(u8, if (eq) |e| l[0..e] else l, " \t"));
        // a bare key means true
        const value = if (eq) |e| try unquote(a, l[e + 1 ..]) else "true";
        try out.append(a, .{ .section = section, .key = key, .value = value });
    }
}

fn lower(a: Allocator, s: str) !str {
    return std.ascii.allocLowerString(a, s);
}

fn unquote(a: Allocator, s: str) !str {
    var out: std.ArrayList(u8) = .empty;
    var quoted = false;
    // out[0..kept] ends inside or right after quotes: not trimmed
    var kept: usize = 0;
    for (std.mem.trimStart(u8, s, " \t")) |ch| {
        if (ch == '"') {
            quoted = !quoted;
            kept = out.items.len;
            continue;
        }
        if (!quoted and (ch == '#' or ch == ';')) break;
        try out.append(a, ch);
        if (quoted) kept = out.items.len;
    }
    var end = out.items.len;
    while (end > kept and (out.items[end - 1] == ' ' or out.items[end - 1] == '\t')) end -= 1;
    return out.items[0..end];
}

fn boolean(v: str) ?bool {
    const yes = [_]str{ "true", "yes", "on", "1" };
    const no = [_]str{ "false", "no", "off", "0" };
    for (yes) |y| if (std.ascii.eqlIgnoreCase(v, y)) return true;
    for (no) |n| if (std.ascii.eqlIgnoreCase(v, n)) return false;
    return null;
}

const attributes = [_]str{ "bold", "dim", "italic", "blink", "reverse", "hidden", "strike", "ul", "underline", "ol", "box", "omit", "none" };

const StyleSpec = struct { fg: ?Rgb = null, bg: ?Rgb = null, omit: bool = false };

fn styleSpec(v: str) StyleSpec {
    var spec: StyleSpec = .{};
    var colours: usize = 0;
    var it = std.mem.tokenizeAny(u8, v, " \t");
    tok: while (it.next()) |t| {
        if (std.mem.eql(u8, t, "omit")) spec.omit = true;
        for (attributes) |attr| if (std.ascii.eqlIgnoreCase(t, attr)) continue :tok;
        // only #rrggbb colours are understood, others keep the default
        const rgb = hex(t);
        switch (colours) {
            0 => spec.fg = rgb,
            1 => spec.bg = rgb,
            else => {},
        }
        colours += 1;
    }
    return spec;
}

fn hex(t: str) ?Rgb {
    if (t.len != 7 or t[0] != '#') return null;
    return .{
        .r = std.fmt.parseInt(u8, t[1..3], 16) catch return null,
        .g = std.fmt.parseInt(u8, t[3..5], 16) catch return null,
        .b = std.fmt.parseInt(u8, t[5..7], 16) catch return null,
    };
}

fn apply(s: *Settings, e: Entry) void {
    const k, const v = .{ e.key, e.value };
    const eql = std.mem.eql;
    if (eql(u8, k, "line-numbers")) {
        s.line_numbers = boolean(v) orelse s.line_numbers;
    } else if (eql(u8, k, "side-by-side")) {
        s.side_by_side = boolean(v) orelse s.side_by_side;
    } else if (eql(u8, k, "light")) {
        if (boolean(v) orelse false) s.theme = .light;
    } else if (eql(u8, k, "dark")) {
        if (boolean(v) orelse false) s.theme = .dark;
    } else if (eql(u8, k, "file-style")) {
        s.header = !styleSpec(v).omit;
    } else if (eql(u8, k, "hunk-header-style")) {
        s.hunk_header = !styleSpec(v).omit;
    } else if (eql(u8, k, "file-decoration-style") or eql(u8, k, "hunk-header-decoration-style")) {
        if (styleSpec(v).fg) |c| s.colours.frame = c;
    } else if (eql(u8, k, "minus-style")) {
        if (styleSpec(v).bg) |c| s.colours.minus_bg = c;
    } else if (eql(u8, k, "minus-emph-style")) {
        if (styleSpec(v).bg) |c| s.colours.minus_emph = c;
    } else if (eql(u8, k, "plus-style")) {
        if (styleSpec(v).bg) |c| s.colours.plus_bg = c;
    } else if (eql(u8, k, "plus-emph-style")) {
        if (styleSpec(v).bg) |c| s.colours.plus_emph = c;
    } else if (eql(u8, k, "line-numbers-minus-style")) {
        if (styleSpec(v).fg) |c| s.colours.minus_number = c;
    } else if (eql(u8, k, "line-numbers-plus-style")) {
        if (styleSpec(v).fg) |c| s.colours.plus_number = c;
    } else if (eql(u8, k, "line-numbers-zero-style")) {
        if (styleSpec(v).fg) |c| s.colours.number = c;
    } else if (eql(u8, k, "line-numbers-left-style") or eql(u8, k, "line-numbers-right-style")) {
        if (styleSpec(v).fg) |c| s.colours.separator = c;
    }
}

test "delta config with features" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var es: std.ArrayList(Entry) = .empty;
    try parse(a,
        \\[core]
        \\    pager = delta
        \\[delta]
        \\    features = latte
        \\    line-numbers = true
        \\[delta "latte"]
        \\    light = true
        \\    minus-style = syntax "#f2cbd0" ; red
        \\    hunk-header-style = omit
        \\    file-decoration-style = "#9ca0b0" box ul
    , &es);
    try std.testing.expectEqual(@as(usize, 7), es.items.len);
    try std.testing.expectEqualStrings("delta.latte", es.items[3].section);
    try std.testing.expectEqualStrings("syntax #f2cbd0", es.items[4].value);
    var s: Settings = .{};
    for (es.items[3..]) |e| apply(&s, e);
    for (es.items[1..3]) |e| apply(&s, e);
    try std.testing.expect(s.line_numbers);
    try std.testing.expectEqual(ThemeChoice.light, s.theme);
    try std.testing.expect(!s.hunk_header);
    try std.testing.expectEqual(@as(u8, 0xf2), s.colours.minus_bg.?.r);
    try std.testing.expectEqual(@as(u8, 0x9c), s.colours.frame.?.r);
}

test "quoted whitespace survives" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings(" ", try unquote(a, " \" \"  # space"));
    try std.testing.expectEqualStrings("a b", try unquote(a, "a b   ; trailing"));
    try std.testing.expectEqualStrings("#9ca0b0 box", try unquote(a, "\"#9ca0b0\" box"));
}
