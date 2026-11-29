const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // deps
    const vex = b.dependency("vex", .{ .target = target, .optimize = optimize }).module("vex");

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
    const install_exe = b.addInstallArtifact(exe, .{});
    b.getInstallStep().dependOn(&install_exe.step);

    // links to tri, which acts on the name it's called by; compare and merge clash with imagemagick and rcs
    var aliases: std.ArrayList([]const u8) = .empty;
    aliases.append(b.allocator, "triff") catch @panic("OOM");
    if (b.option(bool, "aliases", "also install `compare` and `merge`") orelse false) {
        aliases.appendSlice(b.allocator, &.{ "compare", "merge" }) catch @panic("OOM");
    }
    for (aliases.items) |alias| {
        const ln = b.addSystemCommand(&.{ "sh", "-c", "ln -sfn tri \"$1/$2\"", "sh" });
        ln.addDirectoryArg(.{ .relative = .{ .base = .install_bin, .sub_path = "" } });
        ln.addArg(alias);
        ln.has_side_effects = true;
        ln.step.dependOn(&install_exe.step);
        b.getInstallStep().dependOn(&ln.step);
    }

    // man page and shell completions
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

    // tests
    const test_step = b.step("test", "Run unit tests");
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = core })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = exe.root_module })).step);

    const e2e = b.addSystemCommand(&.{"sh"});
    e2e.addFileArg(b.path("test/e2e.sh"));
    e2e.addArtifactArg(exe);
    e2e.addPassthruArgs();
    e2e.has_side_effects = true;
    b.step("e2e", "Run tri over test/fixtures").dependOn(&e2e.step);
}
