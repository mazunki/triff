const cliparse = @import("vex").cliparse;

pub const version = "0.0.0";

pub const command: cliparse.Command = .{
    .name = "tri",
    .version = version,
    .summary = "three-way merge of files and directory trees",
    .completions = true,
    .manpage = true,
    .subcommands = &.{
        @import("compare.zig").command,
        @import("merge.zig").command,
        @import("diff.zig").command,
        @import("config.zig").command,
    },
};
