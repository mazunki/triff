const std = @import("std");
const Io = std.Io;
const cliparse = @import("vex").cliparse;
const m = @import("tri");
const Context = @import("../cli/context.zig").Context;
const output = @import("../cli/output.zig");
const sides_mod = @import("../cli/sides.zig");
const Sides = sides_mod.Sides;
const Questions = @import("../term/questions.zig").Questions;
const report = @import("../term/report.zig");

pub const core = [_]cliparse.Flag{
    .{ .name = "base", .short = 'b', .value = .path, .summary = "common ancestor (omit for a two-way merge)" },
    .{ .name = "verbose", .short = 'v', .summary = "list every file and every value", .description = "list every file and every value, as --summarize none --all-values" },
};
pub const deciding = [_]cliparse.Flag{
    output.grouped(sides_mod.orig_flags[0], "merging"),
    output.grouped(sides_mod.orig_flags[1], "merging"),
    .{ .name = "prefer", .group = "merging", .value = .{ .choice = &.{ "none", "ours", "theirs", "base" } }, .default = "none", .summary = "settle conflicts this way instead of asking" },
    .{ .name = "all", .group = "merging", .summary = "walk all of ours, not just what base/theirs ship" },
    .{ .name = "disabled-suffix", .group = "merging", .value = .text, .hint = "suffix", .summary = "marks a file you turned off", .default = ".disabled" },
    .{ .name = "drop-new-keys", .group = "merging", .summary = "in merged cfgs, drop keys only ours has" },
    .{ .name = "dumb", .group = "merging", .hidden_aliases = &.{"american"}, .summary = "every file as plain lines: no settings, no json" },
    .{ .name = "rename-threshold", .group = "merging", .value = .float, .hint = "0..1", .summary = "similarity needed to call it a rename", .default = "0.5" },
};
pub const showing = [_]cliparse.Flag{
    .{ .name = "all-values", .group = "showing", .summary = "show every side's value, repeats too", .description = "setting rows show every side's value, repeats struck through too" },
    .{ .name = "line-numbers", .group = "showing", .summary = "line numbers in diffs", .default = "delta's" },
    .{ .name = "summarize", .group = "showing", .value = .text, .hint = "kinds|none|all", .summary = "kinds that collapse per directory", .description = "kinds that collapse per directory (default added,modified,deleted,update,renamed,kept)" },
    .{ .name = "summarize-min", .group = "showing", .value = .int, .summary = "files a directory needs to collapse", .default = "20" },
    .{ .name = "summarize-depth", .group = "showing", .value = .int, .summary = "path components a group is named by", .default = "3" },
    output.grouped(output.color_flag, "showing"),
    output.grouped(output.theme_flag, "showing"),
};
pub const flags: []const cliparse.Flag = &(core ++ deciding ++ showing);

pub const sides: []const cliparse.Positional = &.{
    .{ .name = "ours", .path = true },
    .{ .name = "theirs", .path = true },
};

// ask stands in for --ask on commands without it (triff)
pub const How = struct { write: bool, ask: ?output.Ask = null };

pub fn run(ctx: *Context, parsed: *const cliparse.ParsedArgs, how: How) !void {
    const write = how.write;
    const ask = how.ask orelse try output.ask(ctx, parsed);
    if (write and parsed.flagValue("output") == null and m.archive.isZip(parsed.positional(0).?)) {
        std.log.err("can't write into a zip; give -o for where the result goes", .{});
        return error.MissingFlagValue;
    }
    const s = try Sides.open(ctx, parsed, parsed.hasFlag("all"));
    const opts = try output.options(ctx, parsed);
    const p = try m.plan.build(ctx.io, ctx.arena, ctx.gpa, &s.base, &s.ours, &s.theirs, opts);

    var buf: [8192]u8 = undefined;
    var out: Io.File.Writer = .init(.stdout(), ctx.io, &buf);
    const w = &out.interface;
    const t = try output.terminal(ctx, parsed, w);
    const look = try output.look(ctx, parsed, t);
    const mode = if (s.base.kind == .none) "two-way" else "three-way";
    try t.setColor(.bold);
    try w.print("{s} merge of {s} into {s}", .{ mode, s.theirs.path, s.ours.path });
    if (s.base_found) try w.print(", base {s}", .{s.base.path});
    try w.writeAll("\n");
    try t.setColor(.reset);
    // --ask always shows each change as it asks
    const list = parsed.flagBool("list") orelse (!write or ask != .always);
    try report.write(ctx.arena, t, p, try output.summary(ctx, parsed), look, list);
    if (!write) {
        try w.writeAll(if (parsed.hasFlag("dry-run")) "\ndry run; without -n it writes\n" else "\ndry run; `tri merge` writes it\n");
        return w.flush();
    }
    try w.flush();

    // --ask always asks about everything, --prefer or not
    var always: m.apply.Always = undefined;
    var questions: ?Questions = null;
    defer if (questions) |*q| q.close();
    const preferred = if (ask == .always) null else try output.prefer(ctx, parsed);
    const decider: ?m.apply.Decider = if (preferred) |choice| blk: {
        always = .{ .answer = switch (choice) {
            .ours => .ours,
            .theirs => .theirs,
            .base => .base,
        } };
        break :blk always.decider();
    } else if (ask == .never) null else if (Questions.open(ctx.arena, look, ask == .always)) |q| blk: {
        questions = q;
        questions.?.dumb = opts.dumb;
        break :blk questions.?.decider();
    } else if (ask == .always) {
        std.log.err("--ask always, but there is no terminal to ask on", .{});
        return error.NoTerminal;
    } else null;

    const when = try output.write(ctx, parsed);
    var decisions: m.apply.Decisions = .empty;
    if (when == .after) if (decider) |d| {
        decisions = m.apply.decide(ctx.io, ctx.arena, p, &s.base, &s.ours, &s.theirs, opts, d) catch |err| switch (err) {
            error.Quit => {
                try w.writeAll("\nquit; nothing written\n");
                try w.flush();
                return err;
            },
            else => return err,
        };
    };

    const out_path = parsed.flagValue("output");
    var target = s.ours;
    if (out_path) |path| target = m.apply.output(ctx.io, ctx.arena, &s.ours, path) catch |err| switch (err) {
        error.OutputNotEmpty => {
            std.log.err("{s} exists and isn't empty", .{path});
            return error.UnknownFlag;
        },
        else => return err,
    };

    const bak = if (out_path == null) try output.backup(ctx, parsed, s.ours.path) else null;
    switch (when) {
        .after => try m.apply.write(ctx.io, ctx.arena, p, &decisions, &s.base, &target, &s.theirs, bak),
        .along => m.apply.run(ctx.io, ctx.arena, p, &s.base, &target, &s.theirs, opts, decider, bak) catch |err| switch (err) {
            error.Quit => {
                try w.writeAll("\nquit; what was answered before is written\n");
                try w.flush();
                return err;
            },
            else => return err,
        },
    }
    if (parsed.flagBool("update-orig") orelse ctx.settings.update_orig orelse false) {
        const orig = try Sides.orig(ctx, parsed, out_path orelse s.ours.path);
        try m.apply.keepTheirs(ctx.io, &s.theirs, orig);
        try w.print("\ntheirs kept as {s} for the next merge", .{orig});
    }
    if (out_path) |o| {
        try w.print("\nwritten to {s}; {s} untouched\n", .{ o, s.ours.path });
    } else if (bak) |b| {
        try w.print("\napplied; what it replaced is in {s}\n", .{b});
    } else try w.writeAll("\napplied\n");
    try w.flush();
}
