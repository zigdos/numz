// The console as cells
const std = @import("std");
const term = @import("../term.zig");

pub const Color = term.Color;

pub const Cell = packed struct(u32) {
    ch: u21 = ' ',
    fg: u4 = @intFromEnum(Color.light_gray),
    bg: u4 = @intFromEnum(Color.black),
    pad: u3 = 0,
};

pub var cols: u32 = 0;
pub var rows: u32 = 0;
var cells: []Cell = &.{};
var shown: []Cell = &.{};
var out: std.ArrayList(u8) = std.ArrayList(u8).init(term.allocator);
var stale = true;
// Where the console's cursor is (maxInt: unknown):
var tx: u32 = std.math.maxInt(u32);
var ty: u32 = std.math.maxInt(u32);
var attr: ?[2]u4 = null;

// Two changed spans closer than this are written as one:
const merge_gap = 6;

// Raw mode on the alternate screen (term.start)
pub fn enter() void {
    term.start();
    stale = true;
}

pub fn leave() void {
    term.restore();
}

// To the console's size; false without memory
pub fn resize() bool {
    const size = term.screenSize();
    if (size.col == cols and size.row == rows and cells.len != 0) return true;
    const a = term.allocator;
    a.free(cells);
    a.free(shown);
    cells = &.{};
    shown = &.{};
    const n = @as(usize, size.col) * size.row;
    cells = a.alloc(Cell, n) catch return false;
    shown = a.alloc(Cell, n) catch return false;
    @memset(cells, .{});
    cols = size.col;
    rows = size.row;
    stale = true;
    return true;
}

pub fn invalidate() void {
    stale = true;
}

pub fn clear(fg: Color, bg: Color) void {
    @memset(cells, .{ .fg = @intCast(@intFromEnum(fg)), .bg = @intCast(@intFromEnum(bg)) });
}

// A cell is one column: characters the terminal would draw in two
// (CJK, emoji) or none (combining marks, joiners) become one that
// takes one
fn plain(c: u21) u21 {
    return switch (c) {
        // Control characters would move the terminal's cursor:
        '\t', '\n', '\r' => ' ',
        0...0x08, 0x0B, 0x0C, 0x0E...0x1F, 0x7F...0x9F => '?',
        0xA0 => ' ',
        0x0300...0x036F, 0x1AB0...0x1AFF, 0x1DC0...0x1DFF, 0x200B...0x200F, 0x2028...0x202E, 0x2060...0x206F, 0x20D0...0x20FF, 0xFE00...0xFE0F, 0xFE20...0xFE2F, 0xFEFF => ' ',
        0x1100...0x115F, 0x2E80...0x303E, 0x3041...0x33FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xA000...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x1F300...0x1F64F, 0x1F900...0x1F9FF, 0x20000...0x3FFFD => '?',
        else => c,
    };
}

pub fn put(x: u32, y: u32, c: u21, fg: Color, bg: Color) void {
    if (x >= cols or y >= rows) return;
    const ch = plain(c);
    cells[@as(usize, y) * cols + x] = .{ .ch = ch, .fg = @intCast(@intFromEnum(fg)), .bg = @intCast(@intFromEnum(bg)) };
}

pub fn fill(x: u32, y: u32, w: u32, h: u32, c: u21, fg: Color, bg: Color) void {
    var yy = y;
    while (yy < y + h) : (yy += 1) {
        var xx = x;
        while (xx < x + w) : (xx += 1) put(xx, yy, c, fg, bg);
    }
}

// UTF-8 text in at most width cells, the rest of width spaces;
// the cells written
pub fn text(x: u32, y: u32, s: []const u8, width: u32, fg: Color, bg: Color) u32 {
    var n: u32 = 0;
    var i: usize = 0;
    while (n < width and i < s.len) : (n += 1) {
        const len = std.unicode.utf8ByteSequenceLength(s[i]) catch 1;
        var c: u21 = '?';
        if (i + len <= s.len) c = std.unicode.utf8Decode(s[i..][0..len]) catch '?';
        i += if (i + len <= s.len) len else 1;
        put(x + n, y, c, fg, bg);
    }
    var k = n;
    while (k < width) : (k += 1) put(x + k, y, ' ', fg, bg);
    return n;
}

pub fn textWidth(s: []const u8) usize {
    return std.unicode.utf8CountCodepoints(s) catch s.len;
}

// ANSI color order as VGA numbers:
const ansi = [8]u8{ 0, 4, 2, 6, 1, 5, 3, 7 };

fn emit(s: []const u8) void {
    out.appendSlice(s) catch {};
}

fn moveTo(x: u32, y: u32) void {
    if (tx == x and ty == y) return;
    var b: [24]u8 = undefined;
    emit(std.fmt.bufPrint(&b, "\x1b[{d};{d}H", .{ y + 1, x + 1 }) catch return);
    tx = x;
    ty = y;
}

fn setAttr(fg: u4, bg: u4) void {
    if (attr) |a| if (a[0] == fg and a[1] == bg) return;
    attr = .{ fg, bg };
    // Light gray on black as the terminal default colors (39, 49):
    const fg_code: u32 = if (fg == 7 and bg == 0) 39 else if (fg >= 8) 90 + @as(u32, ansi[fg - 8]) else 30 + @as(u32, ansi[fg]);
    const bg_code: u32 = if (bg == 0) 49 else 40 + @as(u32, ansi[bg & 7]);
    var b: [24]u8 = undefined;
    emit(std.fmt.bufPrint(&b, "\x1b[{d};{d}m", .{ fg_code, bg_code }) catch return);
}

fn differs(y: u32, x: u32) bool {
    if (y == rows - 1 and x == cols - 1) return false;
    const i = @as(usize, y) * cols + x;
    return stale or @as(u32, @bitCast(cells[i])) != @as(u32, @bitCast(shown[i]));
}

// Writes only the cells that changed (slow connections),
// never the bottom right one (writing it scrolls). The console's
// cursor goes to cursor, or is hidden if it is null
pub fn flush(cursor: ?[2]u32) void {
    out.clearRetainingCapacity();
    if (stale) {
        attr = null;
        tx = std.math.maxInt(u32);
    }
    var y: u32 = 0;
    while (y < rows) : (y += 1) {
        const base = @as(usize, y) * cols;
        var x: u32 = 0;
        while (x < cols) {
            if (!differs(y, x)) {
                x += 1;
                continue;
            }
            var end = x + 1;
            var s = x + 1;
            while (s < cols) : (s += 1) {
                if (differs(y, s)) {
                    end = s + 1;
                } else if (s + 1 - end >= merge_gap) break;
            }
            if (y == rows - 1) end = @min(end, cols - 1);
            moveTo(x, y);
            for (x..end) |i| {
                const c = cells[base + i];
                setAttr(c.fg, c.bg);
                var b: [4]u8 = undefined;
                const n = std.unicode.utf8Encode(c.ch, &b) catch blk: {
                    b[0] = '?';
                    break :blk 1;
                };
                emit(b[0..n]);
                shown[base + i] = c;
            }
            tx = if (end == cols) std.math.maxInt(u32) else end;
            x = end;
        }
    }
    stale = false;
    // the default colors again, which the console's cursor takes:
    if (out.items.len != 0) setAttr(@intFromEnum(Color.light_gray), @intFromEnum(Color.black));
    const painted = out.items.len != 0;
    if (cursor) |c| moveTo(@min(c[0], cols -| 1), @min(c[1], rows -| 1));
    if (out.items.len == 0) {
        term.showCursor(cursor != null);
        return;
    }
    if (painted) term.showCursor(false);
    term.print(out.items);
    term.showCursor(cursor != null);
}
