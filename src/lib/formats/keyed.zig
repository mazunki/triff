const std = @import("std");
const str = []const u8;
const Allocator = std.mem.Allocator;

pub const Entry = struct {
    value: str,
    span: [2]usize,
    whole: [2]usize,
};

pub const Slot = struct {
    at: usize,
    indent: str = "",
    empty: bool = false,
};

pub const Doc = struct {
    text: str,
    entries: std.array_hash_map.String(Entry) = .empty,
    containers: std.array_hash_map.String(Slot) = .empty,
};

pub const Edit = struct { at: usize, len: usize, text: str };

pub const Format = struct {
    name: str,
    extensions: []const str,
    parse: *const fn (Allocator, str) anyerror!?Doc,
    insert: *const fn (Allocator, into: *const Doc, from: *const Doc, key: str) anyerror!?Edit,
    remove: *const fn (doc: *const Doc, key: str) ?Edit,

    pub fn matches(f: *const Format, rel: str) bool {
        for (f.extensions) |ext| if (std.mem.endsWith(u8, rel, ext)) return true;
        return false;
    }
};

pub fn leaf(key: str) str {
    return if (std.mem.lastIndexOfScalar(u8, key, '/')) |i| key[i + 1 ..] else key;
}

pub fn parent(key: str) str {
    return if (std.mem.lastIndexOfScalar(u8, key, '/')) |i| key[0..i] else "";
}

pub fn isVersionStamp(key: str) bool {
    var name = leaf(key);
    if (name.len > 2 and name[1] == ':') name = name[2..];
    name = std.mem.trim(u8, name, "\"~");
    return std.ascii.endsWithIgnoreCase(name, "version");
}

pub const Note = struct {
    pub const Tag = enum { ours, both, moved, gone, carry, theirs_new };
    tag: Tag,
    key: str,
    base: ?str = null,
    ours: ?str = null,
    theirs: ?str = null,
    to: ?str = null,
};

pub const Setting = struct {
    key: str,
    base: ?str,
    ours: ?str,
    theirs: ?str,
    merged: ?str,
    conflict: bool = false,
};

pub const Result = struct {
    text: []u8,
    notes: []Note,
    settings: []Setting,
    conflicts: usize,
};

pub fn eqlOpt(x: ?str, y: ?str) bool {
    if (x == null or y == null) return x == null and y == null;
    return std.mem.eql(u8, x.?, y.?);
}

fn valueOf(d: *const Doc, key: str) ?str {
    return if (d.entries.get(key)) |e| e.value else null;
}

fn interesting(a: Allocator, B: *const Doc, O: *const Doc, T: *const Doc, M: *const Doc, conflicts: *const std.array_hash_map.String(void)) ![]Setting {
    var keys: std.array_hash_map.String(void) = .empty;
    for ([_]*const Doc{ M, O, T, B }) |d| for (d.entries.keys()) |k| try keys.put(a, k, {});
    var out: std.ArrayList(Setting) = .empty;
    for (keys.keys()) |k| {
        const s: Setting = .{ .key = k, .base = valueOf(B, k), .ours = valueOf(O, k), .theirs = valueOf(T, k), .merged = valueOf(M, k), .conflict = conflicts.contains(k) };
        const moves = !eqlOpt(s.merged, s.ours);
        const ours_own = !eqlOpt(s.ours, s.base) and !eqlOpt(s.ours, s.theirs);
        if (!moves and !ours_own and !s.conflict) continue;
        try out.append(a, s);
    }
    return out.toOwnedSlice(a);
}

pub const Choice = enum { ours, theirs, base };

pub const Options = struct {
    drop_new_keys: bool = false,
    prefer: Choice = .ours,
    choices: ?*const std.array_hash_map.String(Choice) = null,
};

fn eql(x: str, y: str) bool {
    return std.mem.eql(u8, x, y);
}

pub fn merge(a: Allocator, f: *const Format, base: str, ours: str, theirs: str, opts: Options) !?Result {
    const B = try f.parse(a, base) orelse Doc{ .text = base };
    const O = try f.parse(a, ours) orelse return null;
    const T = try f.parse(a, theirs) orelse return null;
    if (O.entries.count() == 0 or T.entries.count() == 0) return null;

    var notes: std.ArrayList(Note) = .empty;
    var edits: std.ArrayList(Edit) = .empty;
    var claimed: std.array_hash_map.String(void) = .empty;
    var conflicts: std.array_hash_map.String(void) = .empty;

    var it = O.entries.iterator();
    while (it.next()) |kv| {
        const k = kv.key_ptr.*;
        const oe = kv.value_ptr.*;
        if (isVersionStamp(k)) continue;
        const be = B.entries.get(k);
        if (be) |b| if (eql(b.value, oe.value)) {
            // theirs' change stands unless the choices keep ours
            if (keepsOurs(opts, k)) {
                if (T.entries.get(k)) |t| {
                    if (!eql(t.value, oe.value)) try edits.append(a, .{ .at = t.span[0], .len = t.span[1] - t.span[0], .text = O.text[oe.span[0]..oe.span[1]] });
                } else if (try f.insert(a, &T, &O, k)) |e| try edits.append(a, e);
            }
            continue;
        };

        var te = T.entries.get(k);
        var moved = false;
        if (te == null and be != null) {
            var found: ?str = null;
            var unique = true;
            var tit = T.entries.iterator();
            while (tit.next()) |tkv| {
                const tk = tkv.key_ptr.*;
                if (B.entries.contains(tk) or claimed.contains(tk)) continue;
                if (!eql(leaf(tk), leaf(k)) or !eql(tkv.value_ptr.value, be.?.value)) continue;
                if (found != null) unique = false;
                found = tk;
            }
            if (found != null and unique) {
                te = T.entries.get(found.?);
                moved = true;
                try claimed.put(a, found.?, {});
                try notes.append(a, .{ .tag = .moved, .key = k, .to = found.?, .base = be.?.value, .ours = oe.value });
            }
        }

        if (te == null) {
            if (be != null or opts.drop_new_keys) {
                try notes.append(a, .{ .tag = .gone, .key = k, .ours = oe.value });
                continue;
            }
            if (try f.insert(a, &T, &O, k)) |e| {
                try edits.append(a, e);
                try notes.append(a, .{ .tag = .carry, .key = k, .ours = oe.value });
            } else try notes.append(a, .{ .tag = .gone, .key = k, .ours = oe.value });
            continue;
        }
        const t = te.?;
        if (eql(t.value, oe.value)) continue;
        if (be == null and B.entries.count() > 0) {
            // both grew a key the base lacks: theirs is a deliberate default, ours likely generated
            try notes.append(a, .{ .tag = .theirs_new, .key = k, .ours = oe.value, .theirs = t.value });
            continue;
        }
        if (be == null) {
            // no base to tell who changed what: ours stays
            try notes.append(a, .{ .tag = .both, .key = k, .ours = oe.value, .theirs = t.value });
            try edits.append(a, .{ .at = t.span[0], .len = t.span[1] - t.span[0], .text = O.text[oe.span[0]..oe.span[1]] });
            continue;
        }
        if (!moved) {
            if (!eql(t.value, be.?.value)) {
                try notes.append(a, .{ .tag = .both, .key = k, .base = be.?.value, .ours = oe.value, .theirs = t.value });
                try conflicts.put(a, k, {});
                const choice = if (opts.choices) |cs| cs.get(k) orelse opts.prefer else opts.prefer;
                switch (choice) {
                    .ours => {},
                    .theirs => continue,
                    .base => {
                        try edits.append(a, .{ .at = t.span[0], .len = t.span[1] - t.span[0], .text = B.text[be.?.span[0]..be.?.span[1]] });
                        continue;
                    },
                }
            } else {
                try notes.append(a, .{ .tag = .ours, .key = k, .base = be.?.value, .ours = oe.value });
            }
        }
        try edits.append(a, .{ .at = t.span[0], .len = t.span[1] - t.span[0], .text = O.text[oe.span[0]..oe.span[1]] });
    }

    // new in theirs: dropped only if the choices keep ours
    var tit = T.entries.iterator();
    while (tit.next()) |kv| {
        const k = kv.key_ptr.*;
        if (O.entries.contains(k) or B.entries.contains(k) or claimed.contains(k)) continue;
        if (!keepsOurs(opts, k)) continue;
        if (f.remove(&T, k)) |e| try edits.append(a, e);
    }

    const text = try applyEdits(a, T.text, edits.items);
    const M = try f.parse(a, text) orelse Doc{ .text = text };
    return .{
        .text = text,
        .notes = try notes.toOwnedSlice(a),
        .settings = try interesting(a, &B, &O, &T, &M, &conflicts),
        .conflicts = conflicts.count(),
    };
}

// base and ours agree on these keys, so either means ours
fn keepsOurs(opts: Options, key: str) bool {
    const cs = opts.choices orelse return false;
    return (cs.get(key) orelse return false) != .theirs;
}

pub fn removeLines(doc: *const Doc, key: str) ?Edit {
    const e = doc.entries.get(key) orelse return null;
    return .{ .at = e.whole[0], .len = e.whole[1] - e.whole[0], .text = "" };
}

fn applyEdits(a: Allocator, text: str, edits: []Edit) ![]u8 {
    std.mem.sort(Edit, edits, {}, struct {
        fn lt(_: void, l: Edit, r: Edit) bool {
            return l.at < r.at;
        }
    }.lt);
    var out: std.ArrayList(u8) = .empty;
    var cursor: usize = 0;
    for (edits) |e| {
        // overlapping a replacement: the first edit wins
        if (e.at < cursor) continue;
        try out.appendSlice(a, text[cursor..e.at]);
        try out.appendSlice(a, e.text);
        cursor = e.at + e.len;
    }
    try out.appendSlice(a, text[cursor..]);
    return out.toOwnedSlice(a);
}

pub const Change = struct {
    key: str,
    before: ?str,
    after: ?str,
};

pub fn changes(a: Allocator, f: *const Format, before: str, after: str) !?[]Change {
    const B = try f.parse(a, before) orelse return null;
    const A = try f.parse(a, after) orelse return null;
    if (B.entries.count() == 0 or A.entries.count() == 0) return null;
    var out: std.ArrayList(Change) = .empty;
    var it = A.entries.iterator();
    while (it.next()) |kv| {
        const old = if (B.entries.get(kv.key_ptr.*)) |e| e.value else null;
        if (old != null and eql(old.?, kv.value_ptr.value)) continue;
        try out.append(a, .{ .key = kv.key_ptr.*, .before = old, .after = kv.value_ptr.value });
    }
    var bit = B.entries.iterator();
    while (bit.next()) |kv| {
        if (A.entries.contains(kv.key_ptr.*)) continue;
        try out.append(a, .{ .key = kv.key_ptr.*, .before = kv.value_ptr.value, .after = null });
    }
    return try out.toOwnedSlice(a);
}
