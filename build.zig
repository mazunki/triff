const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const vex = b.dependency("vex", .{ .target = target, .optimize = optimize }).module("vex");

    // the engine, usable without the cli (gtnh-update, the gui)
    const core = b.addModule("tri", .{
        .root_source_file = b.path("src/lib/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const exe = b.addExecutable(.{
        .name = "tri",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "vex", .module = vex },
                .{ .name = "tri", .module = core },
            },
        }),
    });
    b.installArtifact(exe);
    // `compare` and `merge`: tri, already past its first argument
    for ([_][]const u8{ "compare", "merge" }) |alias| {
        b.getInstallStep().dependOn(&b.addInstallBinFile(b.path(b.fmt("aliases/{s}", .{alias})), alias).step);
    }

    // the man page and shell completions, written by tri itself
    const generated = [_]struct { []const []const u8, []const u8, []const u8 }{
        .{ &.{"manpage"}, "share/man/man1", "tri.1" },
        .{ &.{ "completions", "bash" }, "share/bash-completion/completions", "tri" },
        .{ &.{ "completions", "zsh" }, "share/zsh/site-functions", "_tri" },
    };
    for (generated) |g| {
        const gen = b.addRunArtifact(exe);
        gen.addArgs(g[0]);
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(gen.captureStdOut(.{}), .{ .custom = g[1] }, g[2]).step);
    }

    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Run tri").dependOn(&run.step);

    const test_step = b.step("test", "Run unit tests");
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = core })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = exe.root_module })).step);

    // the whole tool over test/fixtures, compared with test/expected; `-- --update` rewrites them
    const e2e = b.addSystemCommand(&.{"sh"});
    e2e.addFileArg(b.path("test/e2e.sh"));
    e2e.addArtifactArg(exe);
    e2e.addPassthruArgs();
    e2e.has_side_effects = true;
    b.step("e2e", "Run tri over test/fixtures").dependOn(&e2e.step);
}
