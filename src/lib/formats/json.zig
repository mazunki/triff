const std = @import("std");
const str = []const u8;
const Allocator = std.mem.Allocator;
const keyed = @import("keyed.zig");
const Doc = keyed.Doc;

pub const format: keyed.Format = .{ .name = "json", .extensions = &.{".json"}, .parse = parse, .insert = insert, .remove = remove };

const Parser = struct {
    a: Allocator,
    text: str,
    i: usize = 0,
    d: *Doc,

    fn ws(p: *Parser) void {
        while (p.i < p.text.len and std.ascii.isWhitespace(p.text[p.i])) p.i += 1;
    }

    fn peek(p: *Parser) !u8 {
        p.ws();
        if (p.i >= p.text.len) return error.Truncated;
        return p.text[p.i];
    }

    fn string(p: *Parser) !str {
        const start = p.i + 1;
        p.i += 1;
        while (p.i < p.text.len) : (p.i += 1) {
            switch (p.text[p.i]) {
                '\\' => p.i += 1,
                '"' => {
                    p.i += 1;
                    return p.text[start .. p.i - 1];
                },
                else => {},
            }
        }
        return error.Truncated;
    }

    fn composite(p: *Parser) !void {
        var depth: usize = 0;
        while (p.i < p.text.len) {
            switch (p.text[p.i]) {
                '"' => {
                    _ = try p.string();
                    continue;
                },
                '[', '{' => depth += 1,
                ']', '}' => {
                    depth -= 1;
                    if (depth == 0) {
                        p.i += 1;
                        return;
                    }
                },
                else => {},
            }
            p.i += 1;
        }
        return error.Truncated;
    }

    fn value(p: *Parser, path: str, member_start: usize) anyerror!void {
        const c = try p.peek();
        const start = p.i;
        switch (c) {
            '{' => return p.object(path),
            '[' => try p.composite(),
            '"' => _ = try p.string(),
            else => while (p.i < p.text.len and std.mem.indexOfScalar(u8, ",}] \t\r\n", p.text[p.i]) == null) {
                p.i += 1;
            },
        }
        if (p.i == start) return error.Unexpected;
        try p.d.entries.put(p.a, path, .{
            .value = try minify(p.a, p.text[start..p.i]),
            .span = .{ start, p.i },
            .whole = .{ member_start, p.i },
        });
    }

    fn object(p: *Parser, path: str) anyerror!void {
        p.i += 1;
        var last_end: ?usize = null;
        var indent: str = "";
        while (true) {
            switch (try p.peek()) {
                '}' => {
                    try p.d.containers.put(p.a, path, .{
                        .at = last_end orelse p.i,
                        .indent = indent,
                        .empty = last_end == null,
                    });
                    p.i += 1;
                    return;
                },
                ',' => p.i += 1,
                '"' => {
                    const key_start = p.i;
                    const line_start = if (std.mem.lastIndexOfScalar(u8, p.text[0..key_start], '\n')) |n| n + 1 else 0;
                    indent = p.text[line_start..key_start];
                    if (std.mem.trim(u8, indent, " \t").len != 0) indent = "";
                    const key = try p.string();
                    if (try p.peek() != ':') return error.Unexpected;
                    p.i += 1;
                    const child = if (path.len == 0) key else try std.mem.concat(p.a, u8, &.{ path, "/", key });
                    try p.value(child, key_start);
                    last_end = p.i;
                },
                else => return error.Unexpected,
            }
        }
    }
};

fn minify(a: Allocator, s: str) !str {
    if (std.mem.indexOfAny(u8, s, " \t\r\n") == null) return s;
    var out: std.ArrayList(u8) = .empty;
    var quoted = false;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        const ch = s[i];
        if (quoted) {
            try out.append(a, ch);
            if (ch == '\\' and i + 1 < s.len) {
                i += 1;
                try out.append(a, s[i]);
            } else if (ch == '"') quoted = false;
            continue;
        }
        if (ch == '"') quoted = true;
        if (!std.ascii.isWhitespace(ch)) try out.append(a, ch);
    }
    return out.items;
}

fn parse(a: Allocator, text: str) anyerror!?Doc {
    var d: Doc = .{ .text = text };
    var p: Parser = .{ .a = a, .text = text, .d = &d };
    if ((p.peek() catch return null) != '{') return null;
    p.object("") catch return null;
    return d;
}

fn insert(a: Allocator, into: *const Doc, from: *const Doc, key: str) anyerror!?keyed.Edit {
    const slot = into.containers.get(keyed.parent(key)) orelse return null;
    // an empty object has no siblings to take the layout from
    if (slot.empty) return null;
    const e = from.entries.get(key).?;
    const sep = if (slot.indent.len > 0) ",\n" else ", ";
    return .{ .at = slot.at, .len = 0, .text = try std.mem.concat(a, u8, &.{ sep, slot.indent, from.text[e.whole[0]..e.whole[1]] }) };
}

// the comma before it goes too, else the one after
fn remove(doc: *const Doc, key: str) ?keyed.Edit {
    const e = doc.entries.get(key) orelse return null;
    const t = doc.text;
    var lo = e.whole[0];
    while (lo > 0 and std.ascii.isWhitespace(t[lo - 1])) lo -= 1;
    if (lo > 0 and t[lo - 1] == ',') return .{ .at = lo - 1, .len = e.whole[1] - (lo - 1), .text = "" };
    var hi = e.whole[1];
    while (hi < t.len and std.ascii.isWhitespace(t[hi])) hi += 1;
    if (hi < t.len and t[hi] == ',') {
        hi += 1;
        while (hi < t.len and std.ascii.isWhitespace(t[hi])) hi += 1;
        return .{ .at = e.whole[0], .len = hi - e.whole[0], .text = "" };
    }
    return .{ .at = e.whole[0], .len = e.whole[1] - e.whole[0], .text = "" };
}

const testing = std.testing;

test "json merge edits theirs in place" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const base =
        \\{
        \\  "a": 1,
        \\  "nested": { "x": true, "list": [1, 2] }
        \\}
    ;
    const ours =
        \\{"a": 5, "nested": {"x": true, "list": [1, 2, 3]}, "mine": "yes"}
    ;
    const theirs =
        \\{
        \\  "a": 1,
        \\  "nested": { "x": false, "list": [1, 2] },
        \\  "b": 2
        \\}
    ;
    const r = (try keyed.merge(a, &format, base, ours, theirs, .{})).?;
    try testing.expectEqualStrings(
        \\{
        \\  "a": 5,
        \\  "nested": { "x": false, "list": [1, 2, 3] },
        \\  "b": 2,
        \\  "mine": "yes"
        \\}
    , r.text);
}

test "json changes compare values, not layout" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cs = (try keyed.changes(a, &format, "{\"l\": [1, 2], \"s\": \"a b\"}", "{\"l\":[1,2],\"s\":\"a  b\"}")).?;
    try testing.expectEqual(@as(usize, 1), cs.len);
    try testing.expectEqualStrings("s", cs[0].key);
}

test "not an object is not json settings" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expect(try parse(arena.allocator(), "[1, 2]") == null);
}

test "json: choices keep ours over a change and a key only theirs made" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const base =
        \\{
        \\  "a": 1,
        \\  "x": true
        \\}
    ;
    const theirs =
        \\{
        \\  "a": 1,
        \\  "x": false,
        \\  "b": 2
        \\}
    ;
    var choices: std.array_hash_map.String(keyed.Choice) = .empty;
    try choices.put(a, "x", .ours);
    try choices.put(a, "b", .ours);
    const r = (try keyed.merge(a, &format, base, base, theirs, .{ .choices = &choices })).?;
    try testing.expectEqualStrings(base, r.text);
}
