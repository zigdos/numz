// The terminal for docz and numz: termios and ANSI escape sequences on
// Linux, macOS, and the BSDs, the console API on Windows 10 and later.
// While the program runs (start() .. restore()) it is in raw mode on the
// alternate screen.
const std = @import("std");
const builtin = @import("builtin");

const is_windows = builtin.os.tag == .windows;
const posix = std.posix;
const windows = std.os.windows;

pub const allocator = std.heap.smp_allocator;

// ---- Errors and files ----

pub const Error = anyerror;

pub const OpenMode = enum { read, write };

pub const File = struct {
    f: std.fs.File,

    pub fn read(self: File, buf: []u8) Error!usize {
        return self.f.read(buf);
    }

    pub fn size(self: File) Error!u64 {
        return self.f.getEndPos();
    }

    pub fn writeAll(self: File, data: []const u8) Error!void {
        return self.f.writeAll(data);
    }

    pub fn setSize(self: File, n: u64) Error!void {
        return self.f.setEndPos(n);
    }

    pub fn close(self: File) void {
        self.f.close();
    }

    pub fn closeChecked(self: File) Error!void {
        self.f.close();
    }
};

// .read: an existing file; .write: created if missing, an existing file
// keeps its permissions (the caller cuts it to length)
pub fn open(path: []const u8, mode: OpenMode) Error!File {
    const cwd = std.fs.cwd();
    const f = switch (mode) {
        .read => cwd.openFile(path, .{}),
        .write => cwd.createFile(path, .{ .truncate = false, .read = true }),
    } catch |err| return switch (err) {
        error.FileNotFound => error.NotFound,
        else => err,
    };
    return .{ .f = f };
}

pub fn message(err: Error) []const u8 {
    return switch (err) {
        error.NotFound => "not found",
        error.AccessDenied, error.PermissionDenied => "access denied",
        error.IsDir => "is a folder",
        error.NoSpaceLeft, error.DiskQuota => "disk full",
        error.FileTooBig => "file too big",
        error.OutOfMemory => "out of memory",
        error.NameTooLong, error.BadPathName, error.InvalidUtf8, error.InvalidWtf8 => "invalid name",
        error.ReadOnlyFileSystem => "read-only file system",
        error.FileBusy, error.SharingViolation => "file is in use",
        error.InputOutput => "I/O error",
        else => @errorName(err),
    };
}

// ---- Time ----

pub fn millis() u64 {
    return @intCast(std.time.milliTimestamp());
}

pub const Time = struct { year: u16, month: u8, day: u8, hour: u8, minute: u8, second: u8 };

// The local time: the C library's on Unix (it knows the time zone
// rules), GetLocalTime on Windows
pub fn getTime() Time {
    if (is_windows) {
        var st: SYSTEMTIME = undefined;
        GetLocalTime(&st);
        return .{ .year = st.wYear, .month = @intCast(st.wMonth), .day = @intCast(st.wDay), .hour = @intCast(st.wHour), .minute = @intCast(st.wMinute), .second = @intCast(st.wSecond) };
    }
    const now: std.c.time_t = @intCast(std.time.timestamp());
    var tm: Tm = undefined;
    if (localtime_r(&now, &tm) == null) return .{ .year = 1970, .month = 1, .day = 1, .hour = 0, .minute = 0, .second = 0 };
    return .{
        .year = @intCast(tm.year + 1900),
        .month = @intCast(tm.mon + 1),
        .day = @intCast(tm.mday),
        .hour = @intCast(tm.hour),
        .minute = @intCast(tm.min),
        .second = @intCast(@min(tm.sec, 59)),
    };
}

// struct tm's common fields, then room for what each C library adds
const Tm = extern struct {
    sec: c_int,
    min: c_int,
    hour: c_int,
    mday: c_int,
    mon: c_int,
    year: c_int,
    wday: c_int,
    yday: c_int,
    isdst: c_int,
    rest: [64]u8,
};
extern "c" fn localtime_r(t: *const std.c.time_t, tm: *Tm) ?*Tm;

const SYSTEMTIME = extern struct {
    wYear: u16,
    wMonth: u16,
    wDayOfWeek: u16,
    wDay: u16,
    wHour: u16,
    wMinute: u16,
    wSecond: u16,
    wMilliseconds: u16,
};
extern "kernel32" fn GetLocalTime(t: *SYSTEMTIME) callconv(.winapi) void;

// ---- Screen ----

// The 16 colors of a VGA text screen, in its order
pub const Color = enum(u8) {
    black,
    blue,
    green,
    cyan,
    red,
    magenta,
    brown,
    light_gray,
    dark_gray,
    light_blue,
    light_green,
    light_cyan,
    light_red,
    light_magenta,
    yellow,
    white,
};

pub const Pos = struct { col: u32, row: u32 };

pub fn print(str: []const u8) void {
    std.io.getStdOut().writeAll(str) catch {};
}

pub fn printf(comptime fmt: []const u8, args: anytype) void {
    std.io.getStdOut().writer().print(fmt, args) catch {};
}

pub fn showCursor(visible: bool) void {
    print(if (visible) "\x1b[?25h" else "\x1b[?25l");
}

pub fn outputRedirected() bool {
    return !std.io.getStdOut().isTty() or !std.io.getStdIn().isTty();
}

pub fn screenSize() Pos {
    const fallback: Pos = .{ .col = 80, .row = 24 };
    if (is_windows) {
        var info: windows.CONSOLE_SCREEN_BUFFER_INFO = undefined;
        if (windows.kernel32.GetConsoleScreenBufferInfo(std.io.getStdOut().handle, &info) == 0) return fallback;
        const w = info.srWindow;
        return .{ .col = @intCast(w.Right - w.Left + 1), .row = @intCast(w.Bottom - w.Top + 1) };
    }
    var ws: posix.winsize = undefined;
    const fd = posix.STDOUT_FILENO;
    const ok = if (builtin.os.tag == .linux)
        std.os.linux.ioctl(fd, std.os.linux.T.IOCGWINSZ, @intFromPtr(&ws)) == 0
    else
        std.c.ioctl(fd, @bitCast(@as(c_uint, std.c.T.IOCGWINSZ)), &ws) == 0;
    if (!ok or ws.col == 0 or ws.row == 0) return fallback;
    return .{ .col = ws.col, .row = ws.row };
}

// ---- Raw mode ----

var active = false;
var saved_termios: if (is_windows) void else posix.termios = undefined;
var saved_in_mode: windows.DWORD = 0;
var saved_out_mode: windows.DWORD = 0;
var saved_out_cp: windows.UINT = 0;

// Raw mode: Ctrl-C, Ctrl-Z, Ctrl-S, Ctrl-Q, Ctrl-V are ordinary keys.
// In a terminal also xterm's modifyOtherKeys (Ctrl+I, Ctrl+M, Shift+Enter
// as keys of their own) and bracketed paste.
pub fn start() void {
    if (active) return;
    if (is_windows) {
        const in = std.io.getStdIn().handle;
        const out = std.io.getStdOut().handle;
        _ = windows.kernel32.GetConsoleMode(in, &saved_in_mode);
        _ = windows.kernel32.GetConsoleMode(out, &saved_out_mode);
        saved_out_cp = windows.kernel32.GetConsoleOutputCP();
        const window_input = 0x0008;
        const extended_flags = 0x0080; // with quick edit off: the mouse doesn't select
        _ = windows.kernel32.SetConsoleMode(in, window_input | extended_flags);
        const processed_output = 0x0001;
        _ = windows.kernel32.SetConsoleMode(out, processed_output | windows.ENABLE_VIRTUAL_TERMINAL_PROCESSING);
        _ = windows.kernel32.SetConsoleOutputCP(65001); // UTF-8
    } else {
        saved_termios = posix.tcgetattr(posix.STDIN_FILENO) catch return;
        var t = saved_termios;
        t.iflag.BRKINT = false;
        t.iflag.ICRNL = false;
        t.iflag.INPCK = false;
        t.iflag.ISTRIP = false;
        t.iflag.IXON = false;
        t.oflag.OPOST = false;
        t.cflag.CSIZE = .CS8;
        t.lflag.ECHO = false;
        t.lflag.ICANON = false;
        t.lflag.IEXTEN = false;
        t.lflag.ISIG = false;
        t.cc[@intFromEnum(posix.V.MIN)] = 1;
        t.cc[@intFromEnum(posix.V.TIME)] = 0;
        posix.tcsetattr(posix.STDIN_FILENO, .FLUSH, t) catch return;
    }
    active = true;
    print("\x1b[?1049h"); // the alternate screen
    if (!is_windows) print("\x1b[>4;1m\x1b[?2004h");
}

// Back to the terminal as it was; also for a panic, safe to repeat
pub fn restore() void {
    if (!active) return;
    active = false;
    if (!is_windows) print("\x1b[>4;0m\x1b[?2004l");
    print("\x1b[0m\x1b[2J\x1b[H\x1b[?25h\x1b[?1049l");
    if (is_windows) {
        _ = windows.kernel32.SetConsoleMode(std.io.getStdIn().handle, saved_in_mode);
        _ = windows.kernel32.SetConsoleMode(std.io.getStdOut().handle, saved_out_mode);
        if (saved_out_cp != 0) _ = windows.kernel32.SetConsoleOutputCP(saved_out_cp);
    } else {
        posix.tcsetattr(posix.STDIN_FILENO, .FLUSH, saved_termios) catch {};
    }
}

// ---- Keys ----

// char: the character (0 for keys without one); special: a key without
// one; .function: F1 ... F12, the number in char
pub const Key = struct {
    special: Special = .none,
    char: u32 = 0,
    mods: Mods = .{},
};

pub const Special = enum { none, up, down, right, left, home, end, insert, delete, page_up, page_down, esc, function, resized, paste };

pub const Mods = struct {
    shift: bool = false,
    ctrl: bool = false,
    alt: bool = false,
};

var last_size: Pos = .{ .col = 0, .row = 0 };

// Waits for a key; .resized when the window changed size
pub fn readKey() Key {
    while (true) {
        if (nextKeyWithin(100)) |k| return k;
        const size = screenSize();
        if (size.col != last_size.col or size.row != last_size.row) {
            const first = last_size.col == 0;
            last_size = size;
            if (!first) return .{ .special = .resized };
        }
    }
}

// The next key if one is waiting
pub fn pollKey() ?Key {
    return nextKeyWithin(0);
}

fn nextKeyWithin(ms: i32) ?Key {
    return if (is_windows) win.nextKey(ms) else tty.nextKey(ms);
}

// ---- Clipboard ----

// Text the terminal pasted (bracketed paste), until takePaste()
var paste_buf: std.ArrayListUnmanaged(u8) = .{};
var paste_ready = false;

// The pasted text, in a's memory; null: none waiting
pub fn takePaste(a: std.mem.Allocator) ?[]u8 {
    if (!paste_ready) return null;
    paste_ready = false;
    defer paste_buf.clearRetainingCapacity();
    return a.dupe(u8, paste_buf.items) catch null;
}

// The system's clipboard: OSC 52 in a terminal (where the terminal allows
// it), the Windows clipboard on Windows
pub fn clipSet(s: []const u8) void {
    if (is_windows) return win.clipSet(s);
    const enc = std.base64.standard.Encoder;
    const buf = allocator.alloc(u8, enc.calcSize(s.len)) catch return;
    defer allocator.free(buf);
    print("\x1b]52;c;");
    print(enc.encode(buf, s));
    print("\x07");
}

// The system clipboard's text, in a's memory; null: none, or not
// readable (in a terminal its text comes as a paste)
pub fn clipGet(a: std.mem.Allocator) ?[]u8 {
    if (is_windows) return win.clipGet(a);
    return null;
}

// Terminal input: bytes, escape sequences for the special keys
const tty = struct {
    var buf: [256]u8 = undefined;
    var pos: usize = 0;
    var len: usize = 0;

    // A byte, waiting up to ms milliseconds (-1: for ever)
    fn byte(ms: i32) ?u8 {
        if (pos == len) {
            var fds = [_]posix.pollfd{.{ .fd = posix.STDIN_FILENO, .events = posix.POLL.IN, .revents = 0 }};
            const ready = posix.poll(&fds, ms) catch return null;
            if (ready == 0) return null;
            const n = posix.read(posix.STDIN_FILENO, &buf) catch return null;
            if (n == 0) return null;
            pos = 0;
            len = n;
        }
        pos += 1;
        return buf[pos - 1];
    }

    fn nextKey(ms: i32) ?Key {
        const c = byte(ms) orelse return null;
        if (c == 0x1b) return escape();
        return .{ .char = utf8(c) };
    }

    // A character starting with c
    fn utf8(c: u8) u32 {
        if (c < 0x80) return c;
        const n = std.unicode.utf8ByteSequenceLength(c) catch return '?';
        var seq: [4]u8 = .{ c, 0, 0, 0 };
        for (1..n) |i| seq[i] = byte(50) orelse return '?';
        return std.unicode.utf8Decode(seq[0..n]) catch '?';
    }

    // After ESC: a key sequence (ESC [ ... or ESC O ...), Alt with a
    // key, or Esc itself
    fn escape() Key {
        const esc: Key = .{ .special = .esc };
        const intro = byte(30) orelse return esc;
        if (intro == 0x1b) {
            pos -= 1;
            return esc;
        }
        if (intro == 'O') {
            const b = byte(30) orelse return .{ .char = 'O', .mods = .{ .alt = true } };
            return finalKey(b, .{ 0, 0, 0 }, .{});
        }
        if (intro != '[') return .{ .char = utf8(intro), .mods = .{ .alt = true } };
        var params: [3]u32 = .{ 0, 0, 0 };
        var count: usize = 0;
        var final: u8 = 0;
        while (byte(30)) |b| {
            if (b >= '0' and b <= '9') {
                if (count == 0) count = 1;
                if (count <= 3) params[count - 1] = params[count - 1] *% 10 +% (b - '0');
            } else if (b == ';') {
                count += 1;
                if (count == 1) count = 2; // ";5A": empty first parameter
            } else if (b == '[' and count == 0) {
                // The Linux console's F1 ... F5: ESC [ [ A ... E
                const l = byte(30) orelse return esc;
                if (l >= 'A' and l <= 'E') return .{ .special = .function, .char = l - 'A' + 1 };
                return esc;
            } else {
                final = b;
                break;
            }
        }
        // xterm modifiers: 1 + (shift 1, alt 2, ctrl 4)
        var mods: Mods = .{};
        if (params[1] > 1) {
            const m = params[1] - 1;
            mods = .{ .shift = m & 1 != 0, .alt = m & 2 != 0, .ctrl = m & 4 != 0 };
        }
        // modifyOtherKeys: ESC [ 27 ; mods ; code ~, or ESC [ code ; mods u
        if (final == '~' and params[0] == 27) return .{ .char = params[2], .mods = mods };
        if (final == 'u') return .{ .char = params[0], .mods = mods };
        if (final == '~' and params[0] == 200) return pasted();
        return finalKey(final, params, mods);
    }

    fn finalKey(final: u8, params: [3]u32, mods: Mods) Key {
        const special: Special = switch (final) {
            'A' => .up,
            'B' => .down,
            'C' => .right,
            'D' => .left,
            'H' => .home,
            'F' => .end,
            'P', 'Q', 'R', 'S' => return .{ .special = .function, .char = final - 'P' + 1, .mods = mods },
            '~' => switch (params[0]) {
                1, 7 => .home,
                2 => .insert,
                3 => .delete,
                4, 8 => .end,
                5 => .page_up,
                6 => .page_down,
                11...15 => return .{ .special = .function, .char = params[0] - 10, .mods = mods },
                17...21 => return .{ .special = .function, .char = params[0] - 11, .mods = mods },
                23, 24 => return .{ .special = .function, .char = params[0] - 12, .mods = mods },
                else => .none,
            },
            else => .none,
        };
        return .{ .special = special, .mods = mods };
    }

    // Bracketed paste: the text up to ESC [ 201 ~
    fn pasted() Key {
        const end = "\x1b[201~";
        paste_buf.clearRetainingCapacity();
        while (byte(1000)) |b| {
            paste_buf.append(allocator, b) catch break;
            if (std.mem.endsWith(u8, paste_buf.items, end)) {
                paste_buf.shrinkRetainingCapacity(paste_buf.items.len - end.len);
                break;
            }
        }
        paste_ready = true;
        return .{ .special = .paste };
    }
};

// Windows console input: key records; the Windows clipboard
const win = struct {
    const KEY_EVENT_RECORD = extern struct {
        bKeyDown: windows.BOOL,
        wRepeatCount: windows.WORD,
        wVirtualKeyCode: windows.WORD,
        wVirtualScanCode: windows.WORD,
        UnicodeChar: windows.WCHAR,
        dwControlKeyState: windows.DWORD,
    };
    const INPUT_RECORD = extern struct {
        EventType: windows.WORD,
        Event: KEY_EVENT_RECORD, // the largest of the event kinds (16 bytes)
    };
    const key_event = 0x0001;
    const resize_event = 0x0004;

    extern "kernel32" fn ReadConsoleInputW(in: windows.HANDLE, buf: [*]INPUT_RECORD, len: windows.DWORD, read: *windows.DWORD) callconv(.winapi) windows.BOOL;
    extern "kernel32" fn GetNumberOfConsoleInputEvents(in: windows.HANDLE, count: *windows.DWORD) callconv(.winapi) windows.BOOL;

    var high_surrogate: u16 = 0;
    var repeat_key: Key = .{};
    var repeat_left: u16 = 0;

    fn nextKey(ms: i32) ?Key {
        if (repeat_left != 0) {
            repeat_left -= 1;
            return repeat_key;
        }
        const in = std.io.getStdIn().handle;
        while (true) {
            if (ms >= 0) {
                windows.WaitForSingleObject(in, @intCast(ms)) catch return null;
                var count: windows.DWORD = 0;
                if (GetNumberOfConsoleInputEvents(in, &count) == 0 or count == 0) return null;
            }
            var rec: INPUT_RECORD = undefined;
            var got: windows.DWORD = 0;
            if (ReadConsoleInputW(in, @ptrCast(&rec), 1, &got) == 0 or got == 0) return null;
            if (rec.EventType == resize_event) return .{ .special = .resized };
            if (rec.EventType != key_event) continue;
            const e = rec.Event;
            if (e.bKeyDown == 0) continue;
            const k = translate(e) orelse continue;
            if (e.wRepeatCount > 1) {
                repeat_key = k;
                repeat_left = e.wRepeatCount - 1;
            }
            return k;
        }
    }

    fn translate(e: KEY_EVENT_RECORD) ?Key {
        const state = e.dwControlKeyState;
        var mods: Mods = .{
            .shift = state & 0x0010 != 0,
            .ctrl = state & (0x0004 | 0x0008) != 0,
            .alt = state & (0x0001 | 0x0002) != 0,
        };
        // AltGr arrives as right Alt + left Ctrl: a character, not Ctrl
        if (state & 0x0001 != 0 and state & 0x0008 != 0) mods.ctrl = false;
        const vk = e.wVirtualKeyCode;
        if (vk >= 0x70 and vk <= 0x7B) return .{ .special = .function, .char = vk - 0x70 + 1, .mods = mods };
        const special: Special = switch (vk) {
            0x26 => .up,
            0x28 => .down,
            0x27 => .right,
            0x25 => .left,
            0x24 => .home,
            0x23 => .end,
            0x2D => .insert,
            0x2E => .delete,
            0x21 => .page_up,
            0x22 => .page_down,
            0x1B => .esc,
            else => .none,
        };
        if (special != .none) return .{ .special = special, .mods = mods };
        const u = e.UnicodeChar;
        if (u == 0) return null; // Shift, Ctrl ... on their own
        if (u >= 0xD800 and u < 0xDC00) {
            high_surrogate = u;
            return null;
        }
        if (u >= 0xDC00 and u < 0xE000) {
            const hi = high_surrogate;
            high_surrogate = 0;
            if (hi == 0) return null;
            return .{ .char = 0x10000 + ((@as(u32, hi) - 0xD800) << 10) + (u - 0xDC00), .mods = mods };
        }
        return .{ .char = u, .mods = mods };
    }

    const cf_unicode_text = 13;
    const gmem_moveable = 0x0002;

    extern "user32" fn OpenClipboard(owner: ?windows.HWND) callconv(.winapi) windows.BOOL;
    extern "user32" fn CloseClipboard() callconv(.winapi) windows.BOOL;
    extern "user32" fn EmptyClipboard() callconv(.winapi) windows.BOOL;
    extern "user32" fn GetClipboardData(format: windows.UINT) callconv(.winapi) ?windows.HANDLE;
    extern "user32" fn SetClipboardData(format: windows.UINT, mem: windows.HANDLE) callconv(.winapi) ?windows.HANDLE;
    extern "kernel32" fn GlobalAlloc(flags: windows.UINT, bytes: usize) callconv(.winapi) ?windows.HANDLE;
    extern "kernel32" fn GlobalLock(mem: windows.HANDLE) callconv(.winapi) ?*anyopaque;
    extern "kernel32" fn GlobalUnlock(mem: windows.HANDLE) callconv(.winapi) windows.BOOL;
    extern "kernel32" fn GlobalFree(mem: windows.HANDLE) callconv(.winapi) ?windows.HANDLE;

    fn clipSet(s: []const u8) void {
        const wide = std.unicode.utf8ToUtf16LeAllocZ(allocator, s) catch return;
        defer allocator.free(wide);
        const bytes = (wide.len + 1) * 2;
        const mem = GlobalAlloc(gmem_moveable, bytes) orelse return;
        const p: [*]u8 = @ptrCast(GlobalLock(mem) orelse {
            _ = GlobalFree(mem);
            return;
        });
        @memcpy(p[0..bytes], std.mem.sliceAsBytes(wide.ptr[0 .. wide.len + 1]));
        _ = GlobalUnlock(mem);
        if (OpenClipboard(null) == 0) {
            _ = GlobalFree(mem);
            return;
        }
        _ = EmptyClipboard();
        // The clipboard owns the memory once it takes it
        if (SetClipboardData(cf_unicode_text, mem) == null) _ = GlobalFree(mem);
        _ = CloseClipboard();
    }

    fn clipGet(a: std.mem.Allocator) ?[]u8 {
        if (OpenClipboard(null) == 0) return null;
        defer _ = CloseClipboard();
        const mem = GetClipboardData(cf_unicode_text) orelse return null;
        const p: [*:0]const u16 = @ptrCast(@alignCast(GlobalLock(mem) orelse return null));
        defer _ = GlobalUnlock(mem);
        const s = std.unicode.utf16LeToUtf8Alloc(a, std.mem.span(p)) catch return null;
        if (s.len == 0) {
            a.free(s);
            return null;
        }
        return s;
    }
};
