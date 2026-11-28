const std = @import("std");
const str = []const u8;
const Io = std.Io;
const vex = @import("vex");
const cliparse = vex.cliparse;
const tri = @import("tri");
const config = @import("cli/config.zig");
const Context = @import("cli/context.zig").Context;
const merging = @import("commands/merging.zig");
const diffing = @import("commands/diff.zig");
const configuring = @import("commands/config.zig");

test {
    _ = config;
}

const theme_flag: cliparse.Flag = .{ .name = "theme", .value = cliparse.choicesOf(@import("cli/config.zig").ThemeChoice), .summary = "colours for a light or dark terminal (default auto: the config, else ask the terminal)" };

const color_flag = vex.term.color_flag;

const merge_flags: []const cliparse.Flag = &.{
    .{ .name = "base", .short = 'b', .value = .path, .summary = "common ancestor (omit for a two-way merge)" },
    .{ .name = "verbose", .short = 'v', .summary = "list every file and every value (--summarize none --all-values)" },
    .{ .name = "all-values", .summary = "setting rows show every side's value, repeats struck too" },
    .{ .name = "line-numbers", .summary = "line numbers in diffs (default: delta's line-numbers)" },
    .{ .name = "prefer", .value = .{ .choice = &.{ "none", "ours", "theirs", "base" } }, .summary = "settle conflicts this way instead of asking (none: ask)" },
    .{ .name = "summarize", .value = .text, .hint = "kinds|none|all", .summary = "kinds that collapse per directory (default: added,modified,deleted,update,renamed)" },
    .{ .name = "summarize-min", .value = .int, .summary = "files a directory needs to collapse (default 20)" },
    .{ .name = "summarize-depth", .value = .int, .summary = "path components a group is named by (default 3)" },
    .{ .name = "all", .summary = "walk all of ours, not just what base/theirs ship" },
    .{ .name = "disabled-suffix", .value = .text, .hint = "suffix", .summary = "marks a file you turned off (default .disabled)" },
    .{ .name = "drop-new-keys", .summary = "in merged cfgs, drop keys only ours has" },
    .{ .name = "rename-threshold", .value = .float, .hint = "0..1", .summary = "similarity needed to call it a rename (default 0.5)" },
    color_flag,
    theme_flag,
};

const sides: []const cliparse.Positional = &.{
    .{ .name = "ours", .path = true },
    .{ .name = "theirs", .path = true },
};

pub const ROOT: cliparse.Command = .{
    .name = "tri",
    .version = "0.0.0",
    .summary = "three-way merge of files and directory trees",
    .completions = true,
    .manpage = true,
    .subcommands = &.{
        .{
            .name = "compare",
            .summary = "show how ours and theirs differ, and what a merge would do",
            .flags = merge_flags,
            .positionals = sides,
            .handler = merging.compare,
        },
        .{
            .name = "merge",
            .summary = "merge theirs into ours, after a backup (or into a copy, with -o)",
            .flags = merge_flags ++ [_]cliparse.Flag{
                .{ .name = "output", .short = 'o', .value = .path, .summary = "write the result here, ours stays untouched" },
                .{ .name = "ask", .value = cliparse.choicesOf(@import("cli/output.zig").Ask), .summary = "settle every conflict before writing (default), or write as answered" },
            },
            .positionals = sides,
            .handler = merging.merge,
        },
        .{
            .name = "diff",
            .summary = "show base->ours and base->theirs for every changed file (ours->theirs without a base)",
            .flags = &.{
                .{ .name = "base", .short = 'b', .value = .path, .summary = "common ancestor" },
                .{ .name = "file", .short = 'f', .value = .text, .hint = "rel", .summary = "only this path inside the trees" },
                .{ .name = "side-by-side", .short = 'y', .summary = "two columns (default: delta's side-by-side)" },
                .{ .name = "line-numbers", .summary = "line numbers (default: delta's line-numbers)" },
                .{ .name = "width", .short = 'W', .value = .int, .hint = "cols", .summary = "line width for -y (default: the terminal's)" },
                color_flag,
                theme_flag,
            },
            .positionals = sides,
            .handler = diffing.handle,
        },
        .{
            .name = "config",
            .summary = "show the settings in effect, or every setting with its default",
            .flags = &.{
                .{ .name = "default", .summary = "a complete config file with every setting explained" },
            },
            .handler = configuring.handle,
        },
    },
};

// called as `compare` or `merge`, tri is that subcommand
fn command(a: std.mem.Allocator, args: []const str) ![]const str {
    const rest = if (args.len > 1) args[1..] else &.{};
    const called = std.fs.path.basename(args[0]);
    for ([_]str{ "compare", "merge" }) |alias| {
        if (std.mem.eql(u8, called, alias)) return std.mem.concat(a, str, &.{ &.{alias}, rest });
    }
    return rest;
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    var ctx: Context = .{ .io = init.io, .gpa = init.gpa, .arena = arena, .env = init.environ_map };
    ctx.settings = config.load(init.io, arena, init.environ_map) catch |err| blk: {
        std.log.warn("config: {t}", .{err});
        break :blk .{};
    };
    defer ctx.cleanup();
    cliparse.run(init.gpa, &ROOT, &ctx, try command(arena, args)) catch |err| {
        ctx.cleanup();
        if (cliparse.exitCode(err)) |code| std.process.exit(code);
        switch (err) {
            error.FileNotFound => {
                std.log.err("no such file or directory", .{});
                std.process.exit(1);
            },
            error.Quit => std.process.exit(1),
            else => return err,
        }
    };
}
