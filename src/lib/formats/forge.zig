const std = @import("std");
const str = []const u8;
const Allocator = std.mem.Allocator;
const keyed = @import("keyed.zig");
const Doc = keyed.Doc;

pub const cfg: keyed.Format = .{ .name = "forge cfg", .extensions = &.{ ".cfg", ".conf" }, .parse = parse, .insert = insert, .remove = keyed.removeLines };
pub const properties: keyed.Format = .{ .name = "properties", .extensions = &.{".properties"}, .parse = parse, .insert = insert, .remove = keyed.removeLines };

fn trim(s: str) str {
    return std.mem.trim(u8, s, " \t\r\n");
}

fn isComment(s: str) bool {
    return s.len == 0 or s[0] == '#' or s[0] == ';' or s[0] == '!' or std.mem.startsWith(u8, s, "//");
}

fn keyPath(a: Allocator, stack: []const str, name: str) !str {
    var out: std.ArrayList(u8) = .empty;
    for (stack) |c| {
        try out.appendSlice(a, c);
        try out.append(a, '/');
    }
    try out.appendSlice(a, name);
    return out.toOwnedSlice(a);
}

const Line = struct { start: usize, end: usize, next: usize };

fn lineAt(text: str, pos: usize) Line {
    const nl = std.mem.indexOfScalarPos(u8, text, pos, '\n');
    return .{ .start = pos, .end = nl orelse text.len, .next = if (nl) |n| n + 1 else text.len };
}

fn parse(a: Allocator, text: str) anyerror!?Doc {
    var d: Doc = .{ .text = text };
    try d.containers.put(a, "", .{ .at = text.len });
    var stack: std.ArrayList(str) = .empty;
    var pos: usize = 0;
    while (pos < text.len) {
        const l = lineAt(text, pos);
        const raw = text[l.start..l.end];
        const s = trim(raw);
        pos = l.next;
        if (isComment(s)) continue;
        const has_eq = std.mem.indexOfScalar(u8, s, '=') != null;

        if (!has_eq and s[s.len - 1] == '<') {
            var items: std.ArrayList(u8) = .empty;
            const first = pos;
            var close = pos;
            while (close < text.len) {
                const il = lineAt(text, close);
                if (std.mem.eql(u8, trim(text[il.start..il.end]), ">")) break;
                try items.appendSlice(a, trim(text[il.start..il.end]));
                try items.append(a, '\n');
                close = il.next;
            }
            const after = if (close < text.len) lineAt(text, close).next else text.len;
            try d.entries.put(a, try keyPath(a, stack.items, trim(s[0 .. s.len - 1])), .{
                .value = items.items,
                .span = .{ first, close },
                .whole = .{ l.start, after },
            });
            pos = after;
            continue;
        }
        if (!has_eq and s[s.len - 1] == '{') {
            try stack.append(a, std.mem.trim(u8, trim(s[0 .. s.len - 1]), "\""));
            continue;
        }
        if (std.mem.eql(u8, s, "}")) {
            if (stack.items.len > 0) {
                try d.containers.put(a, try keyPath(a, stack.items[0 .. stack.items.len - 1], stack.items[stack.items.len - 1]), .{ .at = l.start });
                _ = stack.pop();
            }
            continue;
        }
        const eq = std.mem.indexOfScalar(u8, raw, '=') orelse continue;
        const key = trim(raw[0..eq]);
        if (key.len == 0) continue;
        var vs = eq + 1;
        while (vs < raw.len and (raw[vs] == ' ' or raw[vs] == '\t')) : (vs += 1) {}
        const ve = std.mem.trimEnd(u8, raw, " \t\r").len;
        try d.entries.put(a, try keyPath(a, stack.items, key), .{
            .value = raw[vs..@max(vs, ve)],
            .span = .{ l.start + vs, l.start + @max(vs, ve) },
            .whole = .{ l.start, l.next },
        });
    }
    return d;
}

fn insert(a: Allocator, into: *const Doc, from: *const Doc, key: str) anyerror!?keyed.Edit {
    const slot = into.containers.get(keyed.parent(key)) orelse return null;
    const e = from.entries.get(key).?;
    var lines = from.text[e.whole[0]..e.whole[1]];
    const needs_nl = lines.len == 0 or lines[lines.len - 1] != '\n';
    const lead = slot.at == into.text.len and into.text.len > 0 and into.text[into.text.len - 1] != '\n';
    if (needs_nl or lead) lines = try std.mem.concat(a, u8, &.{ if (lead) "\n" else "", lines, if (needs_nl) "\n" else "" });
    return .{ .at = slot.at, .len = 0, .text = lines };
}

const testing = std.testing;

test "cfg merge keeps our edits on top of theirs" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const base = "general {\n    I:a=1\n    I:b=1\n    I:c=1\n    S:l <\n        x\n     >\n}\n";
    const ours = "general {\n    I:a=5\n    I:b=1\n    I:c=7\n    I:new=3\n    S:l <\n        x\n        y\n     >\n}\n";
    const theirs = "# changed comment\ngeneral {\n    I:a=1\n    I:b=2\n    I:c=9\n    S:l <\n        x\n     >\n    I:d=4\n}\n";
    const r = (try keyed.merge(a, &cfg, base, ours, theirs, .{})).?;
    try testing.expectEqualStrings(
        "# changed comment\ngeneral {\n    I:a=5\n    I:b=2\n    I:c=7\n    S:l <\n        x\n        y\n     >\n    I:d=4\n    I:new=3\n}\n",
        r.text,
    );
}

test "cfg merge follows a key into a new category" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const r = (try keyed.merge(a, &cfg, "old {\n    I:range=4\n}\n", "old {\n    I:range=12\n}\n", "new {\n    I:range=4\n}\n", .{})).?;
    try testing.expectEqualStrings("new {\n    I:range=12\n}\n", r.text);
    try testing.expectEqual(keyed.Note.Tag.moved, r.notes[0].tag);
}

test "version stamps follow theirs" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const r = (try keyed.merge(a, &properties, "S:version=1\nx=1\n", "S:version=2\nx=5\n", "S:version=3\nx=1\n", .{})).?;
    try testing.expectEqualStrings("S:version=3\nx=5\n", r.text);
}

test "properties carry keys only we have" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const r = (try keyed.merge(a, &properties, "a=1\n", "a=2\nrcon=pw\n", "#new\na=1\nb=0", .{})).?;
    try testing.expectEqualStrings("#new\na=2\nb=0\nrcon=pw\n", r.text);
}

test "changes ignores order and comments" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cs = (try keyed.changes(a, &properties, "#x\nb=2\na=1\nc=3\n", "#y\na=1\nb=5\nd=4\n")).?;
    try testing.expectEqual(@as(usize, 3), cs.len);
    try testing.expectEqualStrings("b", cs[0].key);
    try testing.expectEqualStrings("d", cs[1].key);
    try testing.expectEqualStrings("c", cs[2].key);
}

test "a conflict follows the choice made for it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const base = "motd=stock\nx=1\n";
    const ours = "motd=mine\nx=1\n";
    const theirs = "motd=new\nx=2\n";
    const r = (try keyed.merge(a, &properties, base, ours, theirs, .{})).?;
    try testing.expectEqual(@as(usize, 1), r.conflicts);
    try testing.expectEqualStrings("motd=mine\nx=2\n", r.text);
    var choices: std.array_hash_map.String(keyed.Choice) = .empty;
    try choices.put(a, "motd", .theirs);
    try testing.expectEqualStrings("motd=new\nx=2\n", (try keyed.merge(a, &properties, base, ours, theirs, .{ .choices = &choices })).?.text);
    try testing.expectEqualStrings("motd=stock\nx=2\n", (try keyed.merge(a, &properties, base, ours, theirs, .{ .prefer = .base })).?.text);
}

test "without a base, ours stays" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const r = (try keyed.merge(a, &cfg, "", "c {\n    B:x=true\n}\n", "c {\n    B:x=false\n    B:y=1\n}\n", .{})).?;
    try testing.expectEqualStrings("c {\n    B:x=true\n    B:y=1\n}\n", r.text);
}

test "a key the base lacks takes theirs" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const r = (try keyed.merge(a, &cfg, "c {\n    B:z=0\n}\n", "c {\n    B:z=0\n    B:x=true\n}\n", "c {\n    B:z=0\n    B:x=false\n}\n", .{})).?;
    try testing.expectEqualStrings("c {\n    B:z=0\n    B:x=false\n}\n", r.text);
}

test "cfg: choices keep ours over a change, a removal and a key only theirs made" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const base = "general {\n    I:a=1\n    I:b=1\n}\n";
    const theirs = "general {\n    I:a=2\n    I:c=3\n}\n";
    var choices: std.array_hash_map.String(keyed.Choice) = .empty;
    try choices.put(a, "general/I:a", .ours);
    try choices.put(a, "general/I:b", .ours);
    try choices.put(a, "general/I:c", .ours);
    const r = (try keyed.merge(a, &cfg, base, base, theirs, .{ .choices = &choices })).?;
    const d = (try parse(a, r.text)).?;
    try testing.expectEqualStrings("1", d.entries.get("general/I:a").?.value);
    try testing.expectEqualStrings("1", d.entries.get("general/I:b").?.value);
    try testing.expect(!d.entries.contains("general/I:c"));
}
