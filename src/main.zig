pub const main = @import("commands/_entry.zig").main;

test {
    _ = @import("cli/config.zig");
    _ = @import("term/colour.zig");
}
