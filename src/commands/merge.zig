const cliparse = @import("vex").cliparse;
const Context = @import("../cli/context.zig").Context;
const output = @import("../cli/output.zig");
const merging = @import("merging.zig");

pub const command: cliparse.Command = .{
    .name = "merge",
    .summary = "merge theirs into ours (or into a copy, with -o)",
    .flags = &(merging.core ++ merging.deciding ++ [_]cliparse.Flag{
        .{ .name = "output", .short = 'o', .value = .path, .summary = "write the result here, ours stays untouched" },
        .{ .name = "backup", .group = "writing", .value = .text, .hint = "template", .bare = output.default_backup, .no = "none", .summary = "keep what it replaces, named by the template (default {path}.bak-{timestamp})" },
        .{ .name = "update-orig", .group = "writing", .summary = "after writing, theirs becomes the .orig next to the result: the base for the next merge" },
        .{ .name = "dry-run", .group = "writing", .short = 'n', .summary = "show what it would do and write nothing, as tri compare" },
        .{ .name = "ask", .group = "writing", .value = cliparse.choicesOf(output.Ask), .summary = "ask on the terminal: auto about conflicts if there is one (default), always about every change, never (conflicts keep ours)" },
        .{ .name = "list", .group = "writing", .summary = "list every change before asking or writing (default: only the counts with --ask always)" },
        .{ .name = "write", .group = "writing", .value = cliparse.choicesOf(output.Write), .summary = "write once every conflict is settled (default after), or as each is answered" },
    } ++ merging.showing),
    .usages = &.{ &.{}, &.{"base"} },
    .positionals = merging.sides,
    .handler = handle,
};

fn handle(ctx: *anyopaque, parsed: *const cliparse.ParsedArgs) !void {
    return merging.run(Context.from(ctx), parsed, .{ .write = !parsed.hasFlag("dry-run") });
}
