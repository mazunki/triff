const cliparse = @import("vex").cliparse;
const Context = @import("../cli/context.zig").Context;
const merging = @import("merging.zig");

pub const command: cliparse.Command = .{
    .name = "compare",
    .summary = "show how ours and theirs differ, and what a merge would do",
    .flags = merging.flags,
    .usages = &.{ &.{}, &.{"base"} },
    .positionals = merging.sides,
    .handler = handle,
};

fn handle(ctx: *anyopaque, parsed: *const cliparse.ParsedArgs) !void {
    return merging.run(Context.from(ctx), parsed, .{ .write = false });
}
