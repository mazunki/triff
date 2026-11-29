const cliparse = @import("vex").cliparse;
const Context = @import("../cli/context.zig").Context;
const output = @import("../cli/output.zig");
const merging = @import("merging.zig");
const diff = @import("diff.zig");

// shaped like sdiff
pub const command: cliparse.Command = .{
    .name = "triff",
    .summary = "ours and theirs side by side, or with -o merged into a new file, asking about every change",
    .flags = &.{
        .{ .name = "base", .short = 'b', .value = .path, .summary = "common ancestor (omit for a two-way merge)" },
        @import("../cli/sides.zig").orig_flags[0],
        @import("../cli/sides.zig").orig_flags[1],
        .{ .name = "output", .short = 'o', .value = .path, .summary = "merge into this, asking about every change; ours stays untouched" },
        .{ .name = "side-by-side", .group = "showing", .short = 'y', .summary = "two columns (default); --no-side-by-side for one" },
        diff.context_flag,
        diff.plain_flag,
        .{ .name = "width", .group = "showing", .short = 'W', .value = .int, .hint = "cols", .summary = "line width (default: the terminal's)" },
        output.grouped(output.color_flag, "showing"),
        output.grouped(output.theme_flag, "showing"),
    },
    .usages = &.{ &.{}, &.{"base"}, &.{"output"} },
    .positionals = merging.sides,
    .handler = handle,
};

fn handle(ctx_ptr: *anyopaque, parsed: *const cliparse.ParsedArgs) !void {
    const ctx = Context.from(ctx_ptr);
    if (parsed.flagValue("output") != null) return merging.run(ctx, parsed, .{ .write = true, .ask = .always });
    return diff.run(ctx, parsed, .{ .side_by_side = true, .label = "{path}" });
}
