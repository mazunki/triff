const std = @import("std");
const str = []const u8;
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Side = @import("../tree.zig").Side;
const Options = @import("../plan.zig").Options;

pub const keep_limit = 4 << 20;

pub const isText = @import("../tree.zig").isText;

const Known = struct {
    size: u64,
    hash: ?u64 = null,
    bytes: ?str = null,
};

const Cache = std.array_hash_map.String(Known);

pub const Ctx = struct {
    io: Io,
    a: Allocator,
    gpa: Allocator,
    base: *const Side,
    ours: *const Side,
    theirs: *const Side,
    opts: Options,
    caches: [3]Cache = .{ .empty, .empty, .empty },

    fn cache(c: *Ctx, side: *const Side) *Cache {
        return &c.caches[if (side == c.base) 0 else if (side == c.ours) 1 else 2];
    }

    fn known(c: *Ctx, side: *const Side, rel: str) !*Known {
        const gop = try c.cache(side).getOrPut(c.a, rel);
        if (!gop.found_existing) gop.value_ptr.* = .{ .size = try side.size(c.io, rel) };
        return gop.value_ptr;
    }

    pub fn size(c: *Ctx, side: *const Side, rel: str) !u64 {
        return (try c.known(side, rel)).size;
    }

    fn kept(c: *Ctx, side: *const Side, rel: str) !?str {
        const k = try c.known(side, rel);
        if (k.bytes) |b| return b;
        if (k.size > keep_limit) return null;
        k.bytes = try side.read(c.io, c.a, rel);
        return k.bytes;
    }

    pub fn textIn(c: *Ctx, a: Allocator, side: *const Side, rel: str) !?str {
        const b = try c.kept(side, rel) orelse try side.read(c.io, a, rel);
        return if (isText(b)) b else null;
    }

    pub fn text(c: *Ctx, side: *const Side, rel: str) !?str {
        return c.textIn(c.a, side, rel);
    }

    fn hash(c: *Ctx, side: *const Side, rel: str) !u64 {
        const k = try c.known(side, rel);
        if (k.hash) |h| return h;
        const h = if (try c.kept(side, rel)) |b| std.hash.Wyhash.hash(0, b) else big: {
            const b = try side.read(c.io, c.gpa, rel);
            defer c.gpa.free(b);
            break :big std.hash.Wyhash.hash(0, b);
        };
        k.hash = h;
        return h;
    }

    pub fn same(c: *Ctx, xs: *const Side, xr: ?str, ys: *const Side, yr: ?str) !bool {
        const xh = xs.has(xr);
        const yh = ys.has(yr);
        if (!xh or !yh) return xh == yh;
        if (try c.size(xs, xr.?) != try c.size(ys, yr.?)) return false;
        if (try c.hash(xs, xr.?) != try c.hash(ys, yr.?)) return false;
        // no trusting a hash when the bytes are at hand
        if (try c.kept(xs, xr.?)) |x| if (try c.kept(ys, yr.?)) |y| return std.mem.eql(u8, x, y);
        return true;
    }
};
