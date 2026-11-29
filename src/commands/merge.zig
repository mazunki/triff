const cliparse = @import("vex").cliparse;
const Context = @import("../cli/context.zig").Context;
const output = @import("../cli/output.zig");
const merging = @import("merging.zig");

pub const command: cliparse.Command = .{
    .name = "merge",
    .summary = "merge theirs into ours, after a backup (or into a copy, with -o)",
    .flags = merging.flags ++ [_]cliparse.Flag{
        .{ .name = "output", .short = 'o', .value = .path, .summary = "write the result here, ours stays untouched" },
        .{ .name = "dry-run", .short = 'n', .summary = "show what it would do and write nothing, as tri compare" },
        .{ .name = "ask", .value = cliparse.choicesOf(output.Ask), .summary = "ask on the terminal: auto about conflicts if there is one (default), always about every change, never (conflicts keep ours)" },
        .{ .name = "list", .summary = "list every change before asking or writing (default: only the counts with --ask always)" },
        .{ .name = "write", .value = cliparse.choicesOf(output.Write), .summary = "write once every conflict is settled (default after), or as each is answered" },
    },
    .positionals = merging.sides,
    .handler = handle,
};

fn handle(ctx: *anyopaque, parsed: *const cliparse.ParsedArgs) !void {
    return merging.run(Context.from(ctx), parsed, .{ .write = !parsed.hasFlag("dry-run") });
}
