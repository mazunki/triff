const std = @import("std");
const str = []const u8;
const Allocator = std.mem.Allocator;

pub fn stem(name: str) ?str {
    var i: usize = 1;
    while (i < name.len) : (i += 1) {
        if (name[i] != '-' and name[i] != '_') continue;
        var j = i + 1;
        if (j < name.len and (name[j] == 'v' or name[j] == 'V')) j += 1;
        if (j < name.len and std.ascii.isDigit(name[j])) return name[0..i];
    }
    return null;
}

fn extension(name: str) str {
    return if (std.mem.lastIndexOfScalar(u8, name, '.')) |i| name[i..] else "";
}

pub fn identity(a: Allocator, rel: str, disabled_suffix: str) !?str {
    const plain = if (disabled_suffix.len > 0 and std.mem.endsWith(u8, rel, disabled_suffix))
        rel[0 .. rel.len - disabled_suffix.len]
    else
        rel;
    const base = std.fs.path.basename(plain);
    const s = stem(base) orelse return null;
    const dir = std.fs.path.dirname(plain) orelse "";
    const out = try std.mem.concat(a, u8, &.{ dir, "/", s, extension(base) });
    return std.ascii.lowerString(out, out);
}

fn versionPart(rel: str, disabled_suffix: str) str {
    const plain = if (disabled_suffix.len > 0 and std.mem.endsWith(u8, rel, disabled_suffix))
        rel[0 .. rel.len - disabled_suffix.len]
    else
        rel;
    const base = std.fs.path.basename(plain);
    const s = stem(base) orelse return "";
    const rest = base[s.len..];
    return rest[0 .. rest.len - extension(base).len];
}

pub fn order(x: str, y: str, disabled_suffix: str) std.math.Order {
    var xi = std.mem.tokenizeAny(u8, versionPart(x, disabled_suffix), "-_.+vV ABCDEFGHIJKLMNOPQRSTUWXYZabcdefghijklmnopqrstuwxyz");
    var yi = std.mem.tokenizeAny(u8, versionPart(y, disabled_suffix), "-_.+vV ABCDEFGHIJKLMNOPQRSTUWXYZabcdefghijklmnopqrstuwxyz");
    while (true) {
        const xn = xi.next();
        const yn = yi.next();
        if (xn == null and yn == null) return .eq;
        if (xn == null) return .lt;
        if (yn == null) return .gt;
        const xv = std.fmt.parseInt(u64, xn.?, 10) catch 0;
        const yv = std.fmt.parseInt(u64, yn.?, 10) catch 0;
        if (xv != yv) return std.math.order(xv, yv);
    }
}

const testing = std.testing;

test "order" {
    try testing.expectEqual(std.math.Order.gt, order("mods/Ztones-2.3.3-GTNH-sentient.202611281215.jar", "mods/Ztones-1.7.10-2.2.2.jar", ".disabled"));
    try testing.expectEqual(std.math.Order.lt, order("mods/gregtech-5.09.54.265.jar", "mods/gregtech-5.09.54.277.jar", ".disabled"));
    try testing.expectEqual(std.math.Order.lt, order("mods/ae2-rv3-beta-1095-GTNH.jar", "mods/ae2-rv3-beta-1104-GTNH.jar", ".disabled"));
}

test "stem" {
    try testing.expectEqualStrings("gregtech", stem("gregtech-5.09.54.277.jar").?);
    try testing.expectEqualStrings("Ztones", stem("Ztones-1.7.10-2.2.2.jar").?);
    try testing.expectEqualStrings("appliedenergistics2-rv3-beta", stem("appliedenergistics2-rv3-beta-1104-GTNH.jar").?);
    try testing.expectEqualStrings("salisarcana", stem("salisarcana-v2.7.0.jar").?);
    try testing.expect(stem("DistantHorizons-upstream-preview8.jar") == null);
    try testing.expect(stem("Tier1LV-AAAAAAAAAAAAAAAAAAAAAw==") == null);
}

test "identity ignores the disabled suffix" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualStrings(
        (try identity(a, "mods/chiseltones-1.2.0-GTNH.jar.disabled", ".disabled")).?,
        (try identity(a, "mods/ChiselTones-1.3.0.jar", ".disabled")).?,
    );
}
