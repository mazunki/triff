const std = @import("std");
const str = []const u8;
const Io = std.Io;
const Allocator = std.mem.Allocator;
const tree = @import("tree.zig");
const Side = tree.Side;
const plan = @import("plan.zig");
const keyed = @import("formats/keyed.zig");

pub const Answer = enum { ours, theirs, base, skip, quit };

pub const Resolved = union(enum) {
    // undecided: ours stays, theirs (and the marked-up merge) beside it
    leave,
    keep,
    content: str,
    theirs,
    base,
};

// conflicts missing here are left
pub const Decisions = std.AutoArrayHashMapUnmanaged(usize, Resolved);

pub const Decider = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        begin: *const fn (ptr: *anyopaque, rel: str) anyerror!void,
        setting: *const fn (ptr: *anyopaque, rel: str, s: keyed.Setting) anyerror!Answer,
        whole: *const fn (ptr: *anyopaque, rel: str, c: plan.Conflict, sides: Change) anyerror!Answer,
        change: *const fn (ptr: *anyopaque, act: plan.Action, c: Change) anyerror!Answer,
        every: *const fn (ptr: *anyopaque) bool,
    };
};

pub const Change = struct {
    base: ?str = null,
    ours: ?str = null,
    theirs: ?str = null,
    after: ?str = null,
};

pub const Always = struct {
    answer: Answer,

    pub fn decider(self: *Always) Decider {
        return .{ .ptr = self, .vtable = &.{ .begin = begin, .setting = setting, .whole = whole, .change = change, .every = every } };
    }

    fn every(_: *anyopaque) bool {
        return false;
    }

    fn begin(_: *anyopaque, _: str) anyerror!void {}

    fn setting(ptr: *anyopaque, _: str, _: keyed.Setting) anyerror!Answer {
        return @as(*Always, @ptrCast(@alignCast(ptr))).answer;
    }

    fn whole(ptr: *anyopaque, _: str, _: plan.Conflict, _: Change) anyerror!Answer {
        return @as(*Always, @ptrCast(@alignCast(ptr))).answer;
    }

    fn change(_: *anyopaque, _: plan.Action, _: Change) anyerror!Answer {
        return .theirs;
    }
};

fn settle(io: Io, a: Allocator, act: plan.Action, base: *const Side, ours: *const Side, theirs: *const Side, opts: plan.Options, d: Decider) !?Resolved {
    switch (act.what) {
        .added, .modified, .deleted, .renamed, .update, .merged, .disabled => {},
        else => return null,
    }
    var c: Change = .{};
    if (act.what != .disabled) {
        const was = act.old() orelse act.rel;
        c.ours = try readOpt(io, a, ours, was);
        c.theirs = try readOpt(io, a, theirs, act.rel);
        c.base = try readOpt(io, a, base, was) orelse try readOpt(io, a, base, act.rel);
        c.after = switch (act.what) {
            .merged => |w| w.content,
            .renamed, .update => |m| if (m.merge) |w| w.content else c.theirs,
            else => c.theirs,
        };
    }
    // a moved config: the move is asked about before its settings
    const by_setting: ?plan.Keyed = if (d.vtable.every(d.ptr)) if (act.written()) |w| w.keyed else null else null;
    if (by_setting == null or act.old() != null) switch (try d.vtable.change(d.ptr, act, c)) {
        .quit => return error.Quit,
        .theirs => {},
        .ours, .base, .skip => return .keep,
    };
    const k = by_setting orelse return null;
    return try bySetting(io, a, act.rel, act.old() orelse act.rel, k, base, ours, theirs, opts, d);
}

pub fn output(io: Io, a: Allocator, ours: *const Side, path: str) !Side {
    const cwd = Io.Dir.cwd();
    if (ours.kind == .file) {
        try Io.Dir.copyFile(cwd, ours.path, cwd, path, io, .{ .replace = false, .make_path = true });
        var side: Side = .{ .kind = .file, .path = path, .dir = try cwd.openDir(io, std.fs.path.dirname(path) orelse ".", .{}) };
        for (ours.files.keys()) |rel| try side.files.put(a, rel, std.fs.path.basename(path));
        return side;
    }
    if (cwd.openDir(io, path, .{ .iterate = true })) |existing| {
        var d = existing;
        defer d.close(io);
        var it = d.iterate();
        if (try it.next(io) != null) return error.OutputNotEmpty;
    } else |err| switch (err) {
        error.FileNotFound => {},
        else => return err,
    }
    try cwd.createDirPath(io, path);
    var side: Side = .{ .kind = .dir, .path = path, .dir = try cwd.openDir(io, path, .{}) };
    // real copies: a hard link would write into ours
    for (ours.files.keys(), ours.files.values()) |rel, sub| {
        try Io.Dir.copyFile(ours.dir, sub, side.dir, sub, io, .{ .make_path = true });
        try side.files.put(a, rel, sub);
    }
    return side;
}

pub fn decide(io: Io, a: Allocator, p: plan.Plan, base: *const Side, ours: *const Side, theirs: *const Side, opts: plan.Options, decider: Decider) !Decisions {
    var out: Decisions = .empty;
    for (p.actions, 0..) |act, i| switch (act.what) {
        .both_modified, .both_added => |c| try out.put(a, i, try resolve(io, a, act.rel, c, base, ours, theirs, opts, decider)),
        else => if (try settle(io, a, act, base, ours, theirs, opts, decider)) |res| try out.put(a, i, res),
    };
    return out;
}

pub fn write(io: Io, a: Allocator, p: plan.Plan, decisions: *const Decisions, base: *const Side, target: *const Side, theirs: *const Side, bak: ?str) !void {
    if (bak) |path| try backup(io, a, p, target, path);
    for (p.actions, 0..) |act, i| try perform(io, a, act, decisions.get(i) orelse .leave, base, target, theirs);
}

// what's answered is written before the next question
pub fn run(io: Io, a: Allocator, p: plan.Plan, base: *const Side, target: *const Side, theirs: *const Side, opts: plan.Options, decider: ?Decider, bak: ?str) !void {
    if (bak) |path| try backup(io, a, p, target, path);
    for (p.actions) |act| {
        const res: Resolved = switch (act.what) {
            .both_modified, .both_added => |c| if (decider) |d| try resolve(io, a, act.rel, c, base, target, theirs, opts, d) else .leave,
            else => if (decider) |d| try settle(io, a, act, base, target, theirs, opts, d) orelse .leave else .leave,
        };
        try perform(io, a, act, res, base, target, theirs);
    }
}

fn readOpt(io: Io, a: Allocator, side: *const Side, rel: str) !?str {
    return if (side.has(rel)) try side.read(io, a, rel) else null;
}

fn perform(io: Io, a: Allocator, act: plan.Action, res: Resolved, base: *const Side, ours: *const Side, theirs: *const Side) !void {
    if (res == .keep) return;
    const dst = ours.sub(act.rel);
    switch (act.what) {
        .skipped, .kept, .deleted_by_us, .deleted_by_them => {},
        .deleted => try remove(io, ours, dst),
        .added, .modified => try copy(io, theirs, act.rel, ours, dst),
        .disabled => |d| {
            try copy(io, theirs, act.rel, ours, d.dest);
            if (ours.has(act.rel)) try remove(io, ours, dst);
            if (d.old) |old| try remove(io, ours, ours.sub(old));
        },
        .renamed, .update => |m| {
            if (res == .content) try put(io, ours, dst, res.content) else if (m.merge) |w| try put(io, ours, dst, w.content) else try copy(io, theirs, act.rel, ours, dst);
            try remove(io, ours, ours.sub(m.old));
        },
        .merged => |w| try put(io, ours, dst, if (res == .content) res.content else w.content),
        .both_modified, .both_added => |c| switch (res) {
            .leave => try leave(io, a, act.rel, c, ours, theirs),
            .keep => {},
            .content => |text| try put(io, ours, dst, text),
            .theirs => try copy(io, theirs, act.rel, ours, dst),
            .base => if (base.has(act.rel)) try copy(io, base, act.rel, ours, dst) else try remove(io, ours, dst),
        },
    }
}

fn resolve(io: Io, a: Allocator, rel: str, c: plan.Conflict, base: *const Side, ours: *const Side, theirs: *const Side, opts: plan.Options, d: Decider) !Resolved {
    if (c.cause == .keyed and c.old == null) {
        return (try bySetting(io, a, rel, rel, c.cause.keyed.written.keyed.?, base, ours, theirs, opts, d)) orelse .leave;
    }
    const was = c.old orelse rel;
    const sides: Change = .{
        .base = try readOpt(io, a, base, was) orelse try readOpt(io, a, base, rel),
        .ours = try readOpt(io, a, ours, was),
        .theirs = try readOpt(io, a, theirs, rel),
    };
    return switch (try d.vtable.whole(d.ptr, rel, c, sides)) {
        .quit => error.Quit,
        .skip => .leave,
        .ours => .keep,
        .theirs => .theirs,
        .base => .base,
    };
}

fn bySetting(io: Io, a: Allocator, rel: str, was: str, k: plan.Keyed, base: *const Side, ours: *const Side, theirs: *const Side, opts: plan.Options, d: Decider) !?Resolved {
    const every = d.vtable.every(d.ptr);
    try d.vtable.begin(d.ptr, rel);
    var choices: std.array_hash_map.String(keyed.Choice) = .empty;
    var all_ours = true;
    for (k.settings) |st| {
        // ours' own changes aren't theirs to take
        if (!st.conflict and !(every and !keyed.eqlOpt(st.merged, st.ours))) continue;
        const choice: keyed.Choice = switch (try d.vtable.setting(d.ptr, rel, st)) {
            .quit => return error.Quit,
            .skip => return null,
            .ours => .ours,
            .theirs => .theirs,
            .base => .base,
        };
        if (choice != .ours) all_ours = false;
        try choices.put(a, st.key, choice);
    }
    // all ours: keep ours' own layout rather than rebuilding it on theirs
    if (every and all_ours and choices.count() > 0 and std.mem.eql(u8, rel, was)) return .keep;
    return .{ .content = try plan.remerge(io, a, base, ours, theirs, rel, was, opts, &choices) };
}

fn leave(io: Io, a: Allocator, rel: str, c: plan.Conflict, ours: *const Side, theirs: *const Side) !void {
    const dst = ours.sub(rel);
    try copy(io, theirs, rel, ours, try std.mem.concat(a, u8, &.{ dst, tree.sidecar_theirs }));
    if (c.cause == .text) try put(io, ours, try std.mem.concat(a, u8, &.{ dst, tree.sidecar_conflict }), c.cause.text.markers);
}

fn backup(io: Io, a: Allocator, p: plan.Plan, ours: *const Side, bak: str) !void {
    if (ours.kind == .file) {
        try Io.Dir.copyFile(Io.Dir.cwd(), ours.path, Io.Dir.cwd(), bak, io, .{ .replace = false });
        return;
    }
    const cwd = Io.Dir.cwd();
    try cwd.createDirPath(io, bak);
    var dest = try cwd.openDir(io, bak, .{});
    defer dest.close(io);
    for (p.actions) |act| {
        const lands: ?str = if (act.what == .disabled) act.what.disabled.dest else null;
        for ([_]?str{ act.rel, act.old(), lands }) |maybe| {
            const rel = maybe orelse continue;
            if (!ours.has(rel)) continue;
            Io.Dir.copyFile(ours.dir, ours.sub(rel), dest, rel, io, .{ .make_path = true, .replace = false }) catch |err| switch (err) {
                error.PathAlreadyExists => {},
                else => return err,
            };
        }
    }
    _ = a;
}

pub fn keepTheirs(io: Io, theirs: *const Side, dest: str) !void {
    const cwd = Io.Dir.cwd();
    if (theirs.kind == .file) {
        for (theirs.files.values()) |sub| try Io.Dir.copyFile(theirs.dir, sub, cwd, dest, io, .{ .make_path = true });
        return;
    }
    try cwd.deleteTree(io, dest);
    try cwd.createDirPath(io, dest);
    var out = try cwd.openDir(io, dest, .{});
    defer out.close(io);
    for (theirs.files.values()) |sub| try Io.Dir.copyFile(theirs.dir, sub, out, sub, io, .{ .make_path = true });
}

fn makeParent(io: Io, side: *const Side, sub: str) !void {
    if (std.fs.path.dirname(sub)) |d| try side.dir.createDirPath(io, d);
}

fn copy(io: Io, from: *const Side, rel: str, to: *const Side, sub: str) !void {
    try Io.Dir.copyFile(from.dir, from.sub(rel), to.dir, sub, io, .{ .make_path = true });
}

fn put(io: Io, side: *const Side, sub: str, data: str) !void {
    try makeParent(io, side, sub);
    try side.dir.writeFile(io, .{ .sub_path = sub, .data = data });
}

fn remove(io: Io, side: *const Side, sub: str) !void {
    side.dir.deleteFile(io, sub) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    var d = std.fs.path.dirname(sub);
    while (d) |dir| : (d = std.fs.path.dirname(dir)) {
        side.dir.deleteDir(io, dir) catch break;
    }
}
