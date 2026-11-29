const std = @import("std");
const str = []const u8;
const Io = std.Io;
const Allocator = std.mem.Allocator;
const cliparse = @import("vex").cliparse;
const config = @import("../cli/config.zig");
const Context = @import("../cli/context.zig").Context;
const Rgb = @import("tri").theme.Rgb;

const default_label = @import("diff.zig").default_label;

const defaults =
    \\# ~/.config/tri/config, in git config syntax
    \\#
    \\# [delta] is read from your git config first (~/.config/git/config, ~/.gitconfig),
    \\# so tri looks the way delta does; a [delta] section here overrides it for tri only
    \\
    \\[tri]
    \\    # delta: coloured like delta; unified: plain diffs
    \\    style = delta
    \\    # colours for a light or dark terminal, or terminal: its own 16 colours, so its scheme decides;
    \\    # auto: delta's light/dark if set, else the terminal is asked
    \\    theme = auto
    \\    # settle conflicts without asking: ours, theirs or base; none: as ask says
    \\    prefer = none
    \\    # what tri merge asks on the terminal; auto: conflicts, if there is a terminal,
    \\    # always: every change (no terminal is an error), never: nothing, conflicts keep ours
    \\    ask = auto
    \\    # after: write once every conflict is settled; along: write as you answer
    \\    write = after
    \\    # tri merge keeps what it replaces under this name (as --backup); none: no backup.
    \\    # {path} (ours as given), {name} (its file name), {timestamp} (UTC, 20261129T183512Z), {epoch}
    \\    backup = none
    \\    # without -b, ours with this suffix is the base when it's there (foo.orig, dir.orig/)
    \\    orig-file = true
    \\    orig-suffix = .orig
    \\    # after tri merge writes, theirs becomes that .orig: the base for the next merge (as --update-orig)
    \\    update-orig = false
    \\    # how tri diff names each side of a file: {side} (base, ours, theirs), {rel} (the path
    \\    # inside the trees), {path} (that side's file as you gave it), {name} (its file name)
    \\    label = {side}/{rel}
    \\    # unchanged lines around each change (as -U)
    \\    context = 3
    \\    # only the changed lines: unified, no context, no @@ lines, boxes or line numbers (as -m)
    \\    plain = false
    \\    # kinds that collapse into one line per directory, or none, or all
    \\    summarize = added modified deleted update renamed kept
    \\    # files a directory needs before it collapses
    \\    summarize-min = 20
    \\    # path components a collapsed directory is named by
    \\    summarize-depth = 3
    \\    # show every side's value of a setting, repeats included (on with -v)
    \\    all-values = false
    \\    # drawn for an empty value (a thin space)
    \\    empty = " "
    \\    # between the values of a setting (a thin space)
    \\    separator = " "
    \\
    \\[delta]
    \\    line-numbers = false
    \\    # two columns in tri diff (as -y)
    \\    side-by-side = false
    \\    # omit: no header above each file's diff
    \\    # file-style = omit
    \\    # omit: no box above each hunk
    \\    # hunk-header-style = omit
    \\    # pull in [delta "name"] sections, as in delta
    \\    # features = name
    \\
    \\    # colours are #rrggbb; in the -style keys the second colour is the background
    \\    # minus-style = syntax "#ffe0e0"
    \\    # minus-emph-style = syntax "#ffc0c0"
    \\    # plus-style = syntax "#d0ffd0"
    \\    # plus-emph-style = syntax "#a0efa0"
    \\    # line-numbers-minus-style = "#c0392b"
    \\    # line-numbers-plus-style = "#2e8b57"
    \\    # line-numbers-zero-style = "#9a9a9a"
    \\    # line-numbers-left-style = "#3f6ee8"
    \\    # file-decoration-style = "#3f6ee8"
    \\
;

pub const command: cliparse.Command = .{
    .name = "config",
    .summary = "show the settings in effect, or every setting with its default",
    .flags = &.{
        .{ .name = "default", .summary = "a complete config file with every setting explained" },
    },
    .handler = handle,
};

fn handle(ctx_ptr: *anyopaque, parsed: *const cliparse.ParsedArgs) !void {
    const ctx = Context.from(ctx_ptr);
    var buf: [4096]u8 = undefined;
    var out: Io.File.Writer = .init(.stdout(), ctx.io, &buf);
    const w = &out.interface;
    if (parsed.hasFlag("default")) {
        try w.writeAll(defaults);
    } else {
        try effective(ctx, w);
    }
    try w.flush();
}

fn hex(a: Allocator, c: Rgb) !str {
    return std.fmt.allocPrint(a, "\"#{x:0>2}{x:0>2}{x:0>2}\"", .{ c.r, c.g, c.b });
}

fn line(w: *Io.Writer, key: str, value: ?str) !void {
    if (value) |v| try w.print("    {s} = {s}\n", .{ key, v }) else try w.print("    # {s} unset\n", .{key});
}

fn effective(ctx: *Context, w: *Io.Writer) !void {
    const a = ctx.arena;
    const s = ctx.settings;
    const fs = try config.files(a, ctx.env);
    try w.writeAll("# in effect, read from:\n");
    for ([_]?str{ fs.git[0], fs.git[1], fs.own }) |p| if (p) |path| {
        const there = if (Io.Dir.cwd().access(ctx.io, path, .{})) |_| true else |_| false;
        try w.print("#   {s}{s}\n", .{ path, if (there) "" else " (not there)" });
    };
    try w.writeAll("# `tri config --default` explains every key\n\n[tri]\n");

    try line(w, "style", @tagName(s.style));
    try line(w, "theme", @tagName(s.theme));
    try line(w, "prefer", s.prefer orelse "none");
    try line(w, "ask", s.ask orelse "auto");
    try line(w, "write", s.write orelse "after");
    try line(w, "backup", s.backup orelse "none");
    try line(w, "orig-file", if (s.orig_file orelse true) "true" else "false");
    try line(w, "orig-suffix", s.orig_suffix orelse ".orig");
    try line(w, "update-orig", if (s.update_orig orelse false) "true" else "false");
    try line(w, "label", s.label orelse default_label);
    try line(w, "context", try std.fmt.allocPrint(a, "{d}", .{s.context orelse 3}));
    try line(w, "plain", if (s.plain orelse false) "true" else "false");
    try line(w, "summarize", s.summarize orelse "added modified deleted update renamed kept");
    try line(w, "summarize-min", try std.fmt.allocPrint(a, "{d}", .{s.summarize_min orelse 20}));
    try line(w, "summarize-depth", try std.fmt.allocPrint(a, "{d}", .{s.summarize_depth orelse 3}));
    try line(w, "all-values", if (s.all_values orelse false) "true" else "false");
    try line(w, "empty", try std.fmt.allocPrint(a, "\"{s}\"", .{s.empty orelse "\u{2009}"}));
    try line(w, "separator", try std.fmt.allocPrint(a, "\"{s}\"", .{s.separator orelse "\u{2009}"}));

    try w.writeAll("\n[delta]\n");
    try line(w, "line-numbers", if (s.line_numbers) "true" else "false");
    try line(w, "side-by-side", if (s.side_by_side) "true" else "false");
    if (!s.header) try line(w, "file-style", "omit");
    if (!s.hunk_header) try line(w, "hunk-header-style", "omit");
    const c = s.colours;
    const backgrounds = [_]struct { str, ?Rgb }{
        .{ "minus-style", c.minus_bg },
        .{ "minus-emph-style", c.minus_emph },
        .{ "plus-style", c.plus_bg },
        .{ "plus-emph-style", c.plus_emph },
    };
    for (backgrounds) |b| if (b[1]) |rgb| try line(w, b[0], try std.fmt.allocPrint(a, "syntax {s}", .{try hex(a, rgb)}));
    const foregrounds = [_]struct { str, ?Rgb }{
        .{ "line-numbers-minus-style", c.minus_number },
        .{ "line-numbers-plus-style", c.plus_number },
        .{ "line-numbers-zero-style", c.number },
        .{ "line-numbers-left-style", c.separator },
        .{ "file-decoration-style", c.frame },
    };
    for (foregrounds) |f| if (f[1]) |rgb| try line(w, f[0], try hex(a, rgb));
}
