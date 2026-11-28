const std = @import("std");
const str = []const u8;
const linux = std.os.linux;

pub const Tty = struct {
    fd: linux.fd_t,

    pub fn open() ?Tty {
        const rc = linux.open("/dev/tty", .{ .ACCMODE = .RDWR, .NOCTTY = true, .CLOEXEC = true }, 0);
        if (linux.errno(rc) != .SUCCESS) return null;
        return .{ .fd = @intCast(rc) };
    }

    pub fn close(t: Tty) void {
        _ = linux.close(t.fd);
    }

    pub fn write(t: Tty, s: str) void {
        var rest = s;
        while (rest.len > 0) {
            const rc = linux.write(t.fd, rest.ptr, rest.len);
            if (linux.errno(rc) != .SUCCESS or rc == 0) return;
            rest = rest[rc..];
        }
    }

    pub fn letter(t: Tty, prompt: str, allowed: str, default: u8) u8 {
        while (true) {
            t.write(prompt);
            var buf: [64]u8 = undefined;
            const rc = linux.read(t.fd, &buf, buf.len);
            if (linux.errno(rc) != .SUCCESS or rc == 0) return default;
            const answer = std.mem.trim(u8, buf[0..rc], " \t\r\n");
            if (answer.len == 0) return default;
            const ch = std.ascii.toLower(answer[0]);
            if (std.mem.indexOfScalar(u8, allowed, ch) != null) return ch;
        }
    }
};
