const std = @import("std");
const str = []const u8;
const Io = std.Io;
const Allocator = std.mem.Allocator;

pub const sidecar_theirs = ".tri-theirs";
pub const sidecar_conflict = ".tri-conflict";

pub fn sortPaths(paths: []str) void {
    std.mem.sort(str, paths, {}, struct {
        fn lt(_: void, l: str, r: str) bool {
            return std.mem.order(u8, l, r) == .lt;
        }
    }.lt);
}

pub fn isText(bytes: str) bool {
    return std.mem.indexOfScalar(u8, bytes[0..@min(bytes.len, 8000)], 0) == null;
}

pub const Side = struct {
    pub const Kind = enum { none, dir, file };

    kind: Kind,
    path: str,
    dir: Io.Dir,
    files: std.array_hash_map.String(str) = .empty,

    pub const none: Side = .{ .kind = .none, .path = "", .dir = undefined };

    pub fn has(s: *const Side, rel: ?str) bool {
        return s.kind != .none and rel != null and s.files.contains(rel.?);
    }

    pub fn sub(s: *const Side, rel: str) str {
        return s.files.get(rel) orelse rel;
    }

    pub fn read(s: *const Side, io: Io, a: Allocator, rel: str) ![]u8 {
        return s.dir.readFileAlloc(io, s.sub(rel), a, .unlimited);
    }

    pub fn size(s: *const Side, io: Io, rel: str) !u64 {
        return (try s.dir.statFile(io, s.sub(rel), .{})).size;
    }
};

pub const OpenOptions = struct {
    scope: ?*const std.array_hash_map.String(void) = null,
    rel: ?str = null,
};

pub fn open(io: Io, a: Allocator, path: str, opts: OpenOptions) !Side {
    const st = try Io.Dir.cwd().statFile(io, path, .{});
    if (st.kind == .directory) {
        var side: Side = .{ .kind = .dir, .path = path, .dir = try Io.Dir.cwd().openDir(io, path, .{ .iterate = true }) };
        try walk(io, a, &side, opts.scope);
        return side;
    }
    const parent = std.fs.path.dirname(path) orelse ".";
    const base = std.fs.path.basename(path);
    var side: Side = .{ .kind = .file, .path = path, .dir = try Io.Dir.cwd().openDir(io, parent, .{}) };
    try side.files.put(a, opts.rel orelse base, try a.dupe(u8, base));
    return side;
}

fn walk(io: Io, a: Allocator, side: *Side, scope: ?*const std.array_hash_map.String(void)) !void {
    var w = try side.dir.walkSelectively(a);
    defer w.deinit();
    while (try w.next(io)) |e| {
        if (scope) |sc| if (e.depth() == 1 and !sc.contains(e.basename)) continue;
        var kind = e.kind;
        if (kind == .sym_link) kind = (e.dir.statFile(io, e.basename, .{}) catch continue).kind;
        switch (kind) {
            .directory => try w.enter(io, e),
            .file => {
                if (std.mem.endsWith(u8, e.basename, sidecar_theirs) or std.mem.endsWith(u8, e.basename, sidecar_conflict)) continue;
                const p = try a.dupe(u8, e.path);
                try side.files.put(a, p, p);
            },
            else => {},
        }
    }
}

pub fn topLevel(a: Allocator, sides: []const *const Side) !std.array_hash_map.String(void) {
    var out: std.array_hash_map.String(void) = .empty;
    for (sides) |s| {
        for (s.files.keys()) |rel| {
            const top = if (std.mem.indexOfScalar(u8, rel, std.fs.path.sep)) |i| rel[0..i] else rel;
            try out.put(a, top, {});
        }
    }
    return out;
}
