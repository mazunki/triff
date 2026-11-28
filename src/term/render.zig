const plain = @import("render/plain.zig");
const delta = @import("render/delta.zig");
const setting = @import("render/setting.zig");

pub const Style = plain.Style;
pub const unified = plain.unified;
pub const sideBySide = plain.sideBySide;

pub const Look = delta.Look;
pub const delta_diff = delta.write;
pub const settingRow = setting.settingRow;
