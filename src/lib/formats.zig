const str = []const u8;

pub const keyed = @import("formats/keyed.zig");
pub const forge = @import("formats/forge.zig");
pub const json = @import("formats/json.zig");

pub const all = [_]*const keyed.Format{ &forge.cfg, &forge.properties, &json.format };

pub fn forPath(rel: str) ?*const keyed.Format {
    for (all) |f| if (f.matches(rel)) return f;
    return null;
}

test {
    _ = forge;
    _ = json;
}
