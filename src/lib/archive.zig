const std = @import("std");
const str = []const u8;
const Io = std.Io;
const Allocator = std.mem.Allocator;

pub fn isZip(path: str) bool {
    return std.ascii.endsWithIgnoreCase(path, ".zip");
}

// the root returned is the single top-level folder when everything sits in one
pub fn unpack(io: Io, a: Allocator, zip_path: str, dest: str) !str {
    var file = try Io.Dir.cwd().openFile(io, zip_path, .{});
    defer file.close(io);
    var buf: [64 * 1024]u8 = undefined;
    var reader = file.reader(io, &buf);

    try Io.Dir.cwd().createDirPath(io, dest);
    var out = try Io.Dir.cwd().openDir(io, dest, .{});
    defer out.close(io);

    var diag: std.zip.Diagnostics = .{ .allocator = a };
    try std.zip.extract(out, &reader, .{ .diagnostics = &diag });
    if (diag.root_dir.len == 0) return dest;
    return std.fs.path.join(a, &.{ dest, diag.root_dir });
}

test "unpack, below a shared top-level folder" {
    const io = std.testing.io;
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    // pack/a.txt and pack/sub/b.txt, stored uncompressed
    try tmp.dir.writeFile(io, .{ .sub_path = "t.zip", .data = @embedFile("testdata/pack.zip") });
    const base = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(base);
    const zip = try std.fs.path.join(a, &.{ base, "t.zip" });
    defer a.free(zip);
    const dest = try std.fs.path.join(a, &.{ base, "out" });
    defer a.free(dest);

    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    const root = try unpack(io, arena.allocator(), zip, dest);
    try std.testing.expect(std.mem.endsWith(u8, root, "out/pack"));
    var d = try Io.Dir.cwd().openDir(io, root, .{});
    defer d.close(io);
    var got: [16]u8 = undefined;
    try std.testing.expectEqualStrings("b\n", try d.readFile(io, "sub/b.txt", &got));
}
