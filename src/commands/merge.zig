const cliparse = @import("vex").cliparse;
const Context = @import("../cli/context.zig").Context;
const output = @import("../cli/output.zig");
const merging = @import("merging.zig");

pub const command: cliparse.Command = .{
    .name = "merge",
    .summary = "merge theirs into ours, after a backup (or into a copy, with -o)",
    .flags = merging.flags ++ [_]cliparse.Flag{
        .{ .name = "output", .short = 'o', .value = .path, .summary = "write the result here, ours stays untouched" },
        .{ .name = "ask", .value = cliparse.choicesOf(output.Ask), .summary = "settle every conflict before writing (default), or write as answered" },
    },
    .positionals = merging.sides,
    .handler = handle,
};

fn handle(ctx: *anyopaque, parsed: *const cliparse.ParsedArgs) !void {
    return merging.run(Context.from(ctx), parsed, true);
}
