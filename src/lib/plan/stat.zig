const std = @import("std");
const str = []const u8;
const diff = @import("../diff.zig");
const formats = @import("../formats.zig");
const Side = @import("../tree.zig").Side;
const Stat = @import("../plan.zig").Stat;
const Ctx = @import("ctx.zig").Ctx;

pub fn stat(c: *Ctx, rel: str, xs: *const Side, xr: ?str, ys: ?*const Side, yr: ?str) !?Stat {
    var arena: std.heap.ArenaAllocator = .init(c.gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const x: str = if (xs.has(xr)) try c.textIn(a, xs, xr.?) orelse return null else "";
    const y: str = if (ys != null and ys.?.has(yr)) try c.textIn(a, ys.?, yr.?) orelse return null else "";
    return try between(a, rel, x, y, c.opts.dumb);
}

pub fn between(a: std.mem.Allocator, rel: str, x: str, y: str, dumb: bool) !Stat {
    if (!dumb) if (formats.forPath(rel)) |fmt| if (try formats.keyed.changes(a, fmt, x, y)) |cs| {
        var st: Stat = .{};
        for (cs) |ch| {
            if (ch.before == null) st.add += 1 else if (ch.after == null) st.del += 1 else st.mod += 1;
        }
        return st;
    };
    // a removed line followed by an added one counts as changed
    var st: Stat = .{};
    const os = try diff.ops(a, x, y);
    var i: usize = 0;
    while (i < os.len) {
        if (os[i].tag == .same) {
            i += 1;
            continue;
        }
        var dels: usize = 0;
        var adds: usize = 0;
        while (i < os.len and os[i].tag == .del) : (i += 1) dels += 1;
        while (i < os.len and os[i].tag == .add) : (i += 1) adds += 1;
        const paired = @min(dels, adds);
        st.mod += paired;
        st.del += dels - paired;
        st.add += adds - paired;
    }
    return st;
}
