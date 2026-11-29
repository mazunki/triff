const std = @import("std");
const str = []const u8;
const Io = std.Io;
const cliparse = @import("vex").cliparse;
const m = @import("tri");
const config = @import("config.zig");
const render = @import("../term/render.zig");
const report = @import("../term/report.zig");
const vex = @import("vex");
const Context = @import("context.zig").Context;

pub fn terminal(ctx: *Context, parsed: *const cliparse.ParsedArgs, w: *Io.Writer) !std.Io.Terminal {
    const when = parsed.flagEnum("color", vex.term.When) orelse .auto;
    return .{ .writer = w, .mode = try vex.term.mode(ctx.io, .stdout(), when, ctx.env) };
}

pub fn width(ctx: *Context) usize {
    return vex.term.width(ctx.env);
}

pub fn look(ctx: *Context, parsed: *const cliparse.ParsedArgs, t: std.Io.Terminal) !?render.Look {
    const s = ctx.settings;
    if (t.mode != .escape_codes or s.style == .unified) return null;
    const choice = parsed.flagEnum("theme", config.ThemeChoice) orelse .auto;
    const th: m.theme.Theme = switch (if (choice == .auto) s.theme else choice) {
        .light => .light,
        .dark => .dark,
        .terminal => .terminal,
        .auto => switch (vex.term.background(ctx.env, "TRI_THEME")) {
            .light => .light,
            .dark => .dark,
        },
    };
    var pal = m.theme.palette(th);
    inline for (@typeInfo(config.Colours).@"struct".field_names) |name| {
        if (@field(s.colours, name)) |c| @field(pal, name) = c;
    }
    return .{
        .all_values = parsed.flagBool("all-values") orelse (parsed.hasFlag("verbose") or (s.all_values orelse false)),
        .empty = s.empty orelse "\u{2009}",
        .separator = s.separator orelse "\u{2009}",
        .palette = pal,
        .width = width(ctx),
        .header = s.header,
        .line_numbers = parsed.flagBool("line-numbers") orelse s.line_numbers,
        .hunk_header = s.hunk_header,
        .context = try context(ctx, parsed),
    };
}

pub fn context(ctx: *Context, parsed: *const cliparse.ParsedArgs) !usize {
    return try parsed.flagInt("context", usize) orelse ctx.settings.context orelse 3;
}

pub fn summary(ctx: *Context, parsed: *const cliparse.ParsedArgs) !report.Summary {
    if (parsed.hasFlag("verbose")) return .none;
    var s: report.Summary = .{};
    const kinds = parsed.flagValue("summarize") orelse ctx.settings.summarize;
    if (kinds) |k| s.kinds = report.parseKinds(k) orelse {
        std.log.err("--summarize: unknown kind in '{s}'", .{k});
        return error.UnknownFlag;
    };
    s.min = try parsed.flagInt("summarize-min", usize) orelse ctx.settings.summarize_min orelse s.min;
    s.depth = try parsed.flagInt("summarize-depth", usize) orelse ctx.settings.summarize_depth orelse s.depth;
    return s;
}

pub fn prefer(ctx: *Context, parsed: *const cliparse.ParsedArgs) !?m.formats.keyed.Choice {
    const v = parsed.flagValue("prefer") orelse ctx.settings.prefer orelse return null;
    if (std.mem.eql(u8, v, "none")) return null;
    return std.meta.stringToEnum(m.formats.keyed.Choice, v) orelse {
        std.log.err("[tri] prefer takes none, ours, theirs or base", .{});
        return error.InvalidFlagValue;
    };
}

pub const color_flag = vex.term.color_flag;

pub fn grouped(comptime f: cliparse.Flag, comptime group: []const u8) cliparse.Flag {
    var out = f;
    out.group = group;
    return out;
}
pub const theme_flag: cliparse.Flag = .{ .name = "theme", .value = cliparse.choicesOf(config.ThemeChoice), .default = "auto", .summary = "light or dark colours, or the terminal's own", .description = "colours for a light or dark terminal, or the terminal's own 16; auto takes the config, else asks the terminal" };

pub const Ask = enum { auto, always, never };
pub const Write = enum { after, along };

pub fn ask(ctx: *Context, parsed: *const cliparse.ParsedArgs) !Ask {
    return pick(Ask, parsed, "ask", ctx.settings.ask, .auto);
}

pub fn write(ctx: *Context, parsed: *const cliparse.ParsedArgs) !Write {
    return pick(Write, parsed, "write", ctx.settings.write, .after);
}

fn pick(comptime E: type, parsed: *const cliparse.ParsedArgs, comptime key: str, configured: ?str, default: E) !E {
    if (parsed.flagEnum(key, E)) |v| return v;
    const v = configured orelse return default;
    return std.meta.stringToEnum(E, v) orelse {
        std.log.err("[tri] " ++ key ++ " takes {s}", .{comptime names(E)});
        return error.InvalidFlagValue;
    };
}

fn names(comptime E: type) str {
    comptime var out: str = "";
    for (@typeInfo(E).@"enum".field_names, 0..) |f, i| out = out ++ (if (i == 0) "" else ", ") ++ f;
    return out;
}

pub const default_backup = "{path}.bak-{timestamp}";

pub fn backup(ctx: *Context, parsed: *const cliparse.ParsedArgs, ours: str) !?str {
    const template = parsed.flagValue("backup") orelse ctx.settings.backup orelse return null;
    if (std.mem.eql(u8, template, "none")) return null;
    const secs: u64 = @intCast(@divFloor(std.Io.Clock.now(.real, ctx.io).toMilliseconds(), 1000));
    const es: std.time.epoch.EpochSeconds = .{ .secs = secs };
    const yd = es.getEpochDay().calculateYearDay();
    const md = yd.calculateMonthDay();
    const ds = es.getDaySeconds();
    const stamp = try std.fmt.allocPrint(ctx.arena, "{d:0>4}{d:0>2}{d:0>2}T{d:0>2}{d:0>2}{d:0>2}Z", .{ yd.year, md.month.numeric(), md.day_index + 1, ds.getHoursIntoDay(), ds.getMinutesIntoHour(), ds.getSecondsIntoMinute() });
    const path = std.mem.trimEnd(u8, ours, "/");
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < template.len) {
        const fill: ?str = for ([_]struct { str, str }{
            .{ "{path}", path },
            .{ "{name}", std.fs.path.basename(path) },
            .{ "{timestamp}", stamp },
            .{ "{epoch}", try std.fmt.allocPrint(ctx.arena, "{d}", .{secs}) },
        }) |p| {
            if (std.mem.startsWith(u8, template[i..], p[0])) {
                i += p[0].len;
                break p[1];
            }
        } else null;
        if (fill) |f| try out.appendSlice(ctx.arena, f) else {
            try out.append(ctx.arena, template[i]);
            i += 1;
        }
    }
    return out.items;
}

pub fn options(ctx: *Context, parsed: *const cliparse.ParsedArgs) !m.plan.Options {
    var o: m.plan.Options = .{ .drop_new_keys = parsed.hasFlag("drop-new-keys"), .prefer = try prefer(ctx, parsed) orelse .ours };
    if (parsed.flagValue("disabled-suffix")) |s| o.disabled_suffix = s;
    if (try parsed.flagFloat("rename-threshold", f64)) |t| o.rename_threshold = t;
    o.every_kept = parsed.hasFlag("verbose");
    o.dumb = parsed.hasFlag("dumb");
    return o;
}
