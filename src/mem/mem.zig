//! Operations on slices and bytes that `std.mem` does not have.
//!
//! The overview of the module is in `docs/mem.md`, beside this file.
//!
//! ```zig
//! // Show the last lines of a long log, with no allocation.
//! const output = "build\nlink\nerror: no main\n";
//! std.debug.assert(std.mem.eql(u8, stdx.mem.tailLines(output, 1), "error: no main\n"));
//! ```
//!
//! `findWord` and `findLastNonZero` come from baskingspot/stdx. See THIRD_PARTY.md.
//!
//! `copy`, `move` and `set` are the work of `@memcpy`, `@memmove` and `@memset`,
//! with code of `stdx`. They are much faster for short lengths that are not known
//! before the program runs, and slower for some other lengths. `bytes.zig` has
//! the measured times. `SlotMap` gives handles that stay safe after a removal.
//! `head`, `tail`, `headLines` and `tailLines` give the ends of a list or text.

const std = @import("std");
const assert = std.debug.assert;
const kernels = @import("bytes.zig");

// docs:context var buffer: [64]u8 = undefined;
// docs:context var name: []const u8 = undefined;
// docs:context var start: usize = undefined;
// docs:context var end: usize = undefined;
// docs:context var history: std.ArrayList(u8) = undefined;
// docs:context var log_text: []const u8 = undefined;
// docs:context var compiler_output: []const u8 = undefined;
// docs:context var text: []const u8 = undefined;
// docs:context var iterator: stdx.mem.LineIterator = undefined;
// docs:context var config_text: []const u8 = undefined;
// docs:context var parseLine: *const fn (usize, []const u8) anyerror!void = undefined;
// docs:context var check: *const fn ([]const u8) anyerror!void = undefined;
// docs:context var page: []const u8 = undefined;
// docs:context var size: stdx.mem.ByteSize = undefined;

/// A map from handles to values, for references that stay safe after a removal.
pub const SlotMap = @import("SlotMap.zig").SlotMap;

/// Copies `source` to the start of `dest`. The two must not overlap. Use `move`
/// for ranges that can overlap.
///
/// It does the work of `@memcpy`, with code from `stdx` when the program runs.
/// When the compiler knows the length, `@memcpy` can be faster.
///
/// In a safe build, the program stops when `dest` is shorter than `source`.
/// It also stops when the ranges overlap.
///
/// ```zig
/// stdx.mem.copy(u8, &buffer, name);
/// ```
pub inline fn copy(
    /// The type of one item.
    comptime T: type,
    /// Receives the items. It must be at least as long as `source`. Items after
    /// that length do not change.
    dest: []T,
    /// The items to copy.
    source: []const T,
) void {
    assert(dest.len >= source.len);
    if (@sizeOf(T) == 0) return;
    if (@inComptime()) return @memcpy(dest[0..source.len], source);

    const len = source.len * @sizeOf(T);
    // The ranges do not overlap. It is a bug of the caller if they do.
    assert(@intFromPtr(dest.ptr) -% @intFromPtr(source.ptr) >= len);
    assert(@intFromPtr(source.ptr) -% @intFromPtr(dest.ptr) >= len);

    kernels.copy(@ptrCast(dest.ptr), @ptrCast(source.ptr), len, false);
}

/// Copies `source` to the start of `dest`. The two can overlap.
///
/// It does the work of `@memmove`, with code from `stdx` when the program runs.
/// In a safe build, the program stops when `dest` is shorter than `source`.
///
/// ```zig
/// stdx.mem.move(u8, &buffer, buffer[start..end]);
/// ```
pub inline fn move(
    /// The type of one item.
    comptime T: type,
    /// Receives the items. It must be at least as long as `source`. Items after
    /// that length do not change.
    dest: []T,
    /// The items to copy.
    source: []const T,
) void {
    assert(dest.len >= source.len);
    if (@sizeOf(T) == 0) return;
    if (@inComptime()) return @memmove(dest[0..source.len], source);

    kernels.copy(@ptrCast(dest.ptr), @ptrCast(source.ptr), source.len * @sizeOf(T), true);
}

/// Writes `value` to each item of `dest`.
///
/// It does the work of `@memset`. It uses code from `stdx` when the program
/// runs, `T` has a unique byte representation and each byte of `value` is the
/// same. This is true for each `u8` and for an integer zero. Other values, such
/// as a float, use `@memset`.
///
/// ```zig
/// stdx.mem.set(u8, &buffer, 0);
/// ```
pub inline fn set(
    /// The type of one item.
    comptime T: type,
    /// The items to write.
    dest: []T,
    /// The value of each item.
    value: T,
) void {
    if (@sizeOf(T) == 0) return;

    if (comptime std.meta.hasUniqueRepresentation(T)) {
        if (!@inComptime()) {
            const item = std.mem.asBytes(&value);

            if (@sizeOf(T) == 1 or std.mem.allEqual(u8, item, item[0])) {
                return kernels.set(@ptrCast(dest.ptr), item[0], dest.len * @sizeOf(T));
            }
        }
    }

    @memset(dest, value);
}

/// The slice type of `items` without a sentinel, because a part of a list does
/// not end where the list ends.
fn Part(
    /// A slice, or a pointer to an array.
    comptime Items: type,
) type {
    return std.meta.AbsorbSentinel(std.meta.Slice(Items));
}

/// The first `count` items, or all of them when there are fewer. The result
/// points into `items`.
///
/// ```zig
/// const newest = stdx.mem.head(history.items, 10);
/// ```
pub fn head(
    /// A slice, or a pointer to an array. The result is const when this is.
    items: anytype,
    /// The largest number of items to return.
    count: usize,
) Part(@TypeOf(items)) {
    return items[0..@min(count, items.len)];
}

/// The last `count` items, or all of them when there are fewer. The result
/// points into `items`.
///
/// ```zig
/// const recent = stdx.mem.tail(history.items, 10);
/// ```
pub fn tail(
    /// A slice, or a pointer to an array. The result is const when this is.
    items: anytype,
    /// The largest number of items to return.
    count: usize,
) Part(@TypeOf(items)) {
    return items[items.len - @min(count, items.len) ..];
}

/// The first `count` lines of `text`, with their newlines, or all of it when
/// it has fewer. The result points into `text`. A line is as `lines` has it.
///
/// ```zig
/// const preview = stdx.mem.headLines(log_text, 10);
/// ```
pub fn headLines(
    /// The text. It does not have to end with a newline.
    text: []const u8,
    /// The largest number of lines to return.
    count: usize,
) []const u8 {
    var iterator = lines(text);
    var taken: usize = 0;
    while (taken < count and iterator.next() != null) taken += 1;

    return text[0..iterator.index];
}

/// The last `count` lines of `text`, or all of it when it has fewer. The result
/// points into `text`. A line is as `lines` has it.
///
/// It reads from the end, so the time depends on the result and not on the
/// length of `text`.
///
/// ```zig
/// const errors = stdx.mem.tailLines(compiler_output, 20);
/// ```
pub fn tailLines(
    /// The text. It does not have to end with a newline.
    text: []const u8,
    /// The largest number of lines to return.
    count: usize,
) []const u8 {
    if (count == 0) return text[text.len..];

    // A final newline ends the last line. It does not start one more.
    var end = if (std.mem.endsWith(u8, text, "\n")) text.len - 1 else text.len;
    for (0..count) |_| {
        end = std.mem.findScalarLast(u8, text[0..end], '\n') orelse return text;
    }

    return text[end + 1 ..];
}

/// One line of a text.
///
/// ```zig
/// var iterator = stdx.mem.lines("one\ntwo\n");
/// const line: stdx.mem.Line = iterator.next().?; // "one", line 1, offset 0
/// ```
pub const Line = struct {
    /// The line without `\n` or `\r\n`.
    text: []const u8,
    /// The first line is 1.
    number: usize,
    /// The index of the first byte of the line in the input.
    offset: usize,
};

/// Made by `lines`. The lines point into the input.
///
/// ```zig
/// var iterator: stdx.mem.LineIterator = stdx.mem.lines(text);
/// while (iterator.next()) |line| std.debug.print("{d}: {s}\n", .{ line.number, line.text });
/// ```
pub const LineIterator = struct {
    /// The input, which the caller owns.
    buffer: []const u8,
    /// The first byte of the next line.
    index: usize,
    /// The number of the last line that `next` returned.
    number: usize,

    /// Returns the next line and steps past it. Returns null after the last line.
    ///
    /// ```zig
    /// while (iterator.next()) |line| try check(line.text);
    /// ```
    pub fn next(
        /// The iterator.
        iterator: *LineIterator,
    ) ?Line {
        const line = iterator.peek() orelse return null;
        const end = std.mem.findScalarPos(u8, iterator.buffer, iterator.index, '\n');

        iterator.index = if (end) |newline| newline + 1 else iterator.buffer.len;
        iterator.number = line.number;

        return line;
    }

    /// The line that `next` returns, without a step. Returns null at the end.
    ///
    /// ```zig
    /// // Read the indented lines that follow a title.
    /// while (iterator.peek()) |line| {
    ///     if (!std.mem.startsWith(u8, line.text, " ")) break;
    ///     _ = iterator.next();
    /// }
    /// ```
    pub fn peek(
        /// The iterator.
        iterator: *const LineIterator,
    ) ?Line {
        if (iterator.index == iterator.buffer.len) return null;

        const unread = iterator.rest();
        const end = std.mem.findScalar(u8, unread, '\n');
        const text = if (end) |newline| std.mem.cutSuffix(u8, unread[0..newline], "\r") orelse
            unread[0..newline] else unread;

        return .{ .text = text, .number = iterator.number + 1, .offset = iterator.index };
    }

    /// The input that `next` did not return yet.
    ///
    /// ```zig
    /// // The headers ended at an empty line. The remainder is the body.
    /// const body = iterator.rest();
    /// ```
    pub fn rest(
        /// The iterator.
        iterator: *const LineIterator,
    ) []const u8 {
        return iterator.buffer[iterator.index..];
    }
};

/// Iterates the lines of `buffer`. A final newline does not add an empty line,
/// and a `\r` without a `\n` is text.
///
/// ```zig
/// var iterator = stdx.mem.lines(config_text);
/// while (iterator.next()) |line| try parseLine(line.number, line.text);
/// ```
///
/// Returns an iterator that points into `buffer`. It does not allocate.
pub fn lines(
    /// The text, which must stay valid while you use the iterator and its lines.
    buffer: []const u8,
) LineIterator {
    return .{ .buffer = buffer, .index = 0, .number = 0 };
}

/// The index of the first `needle` in `haystack` that is a whole word, or null.
///
/// `isWord` tells which bytes are part of a word. The bytes before and after a
/// match are not. An empty `needle` gives null.
///
/// ```zig
/// // Finds "id" as a name, and not the "id" in "width".
/// const index = stdx.mem.findWord("width = id", "id", std.ascii.isAlphanumeric); // 8
/// ```
pub fn findWord(
    /// The text to search.
    haystack: []const u8,
    /// The word to find. Its own bytes can be any bytes.
    needle: []const u8,
    /// Tells if a byte is part of a word.
    comptime isWord: fn (
        /// One byte of the text.
        byte: u8,
    ) bool,
) ?usize {
    if (needle.len == 0) return null;

    var start: usize = 0;
    // Each match moves `start` forward, so the loop ends.
    while (std.mem.findPos(u8, haystack, start, needle)) |index| : (start = index + 1) {
        const end = index + needle.len;
        const starts_word = index == 0 or !isWord(haystack[index - 1]);
        const ends_word = end == haystack.len or !isWord(haystack[end]);

        if (starts_word and ends_word) return index;
    }

    return null;
}

/// The index of the last byte that is not zero, or null.
///
/// It gives the result of `std.mem.findLastNone(u8, bytes, &.{0})`, but it reads
/// one vector at a time. Use it for large blocks with zeros at the end.
///
/// Returns null when each byte is zero, or when `bytes` is empty.
///
/// ```zig
/// // Write only the part of a page that holds data.
/// const used = if (stdx.mem.findLastNonZero(page)) |last| page[0 .. last + 1] else page[0..0];
/// ```
pub fn findLastNonZero(
    /// The bytes to search.
    bytes: []const u8,
) ?usize {
    var end = bytes.len;

    if (std.simd.suggestVectorLength(u8)) |block_len| {
        const Block = @Vector(block_len, u8);
        const Mask = @Int(.unsigned, block_len);

        while (end >= block_len) : (end -= block_len) {
            const block: Block = bytes[end - block_len ..][0..block_len].*;
            const mask: Mask = @bitCast(block != @as(Block, @splat(0)));

            // `std.simd.lastTrue` gives slower code on aarch64.
            if (mask != 0) return end - 1 - @clz(mask);
        }
    }

    while (end > 0) {
        end -= 1;

        if (bytes[end] != 0) return end;
    }

    return null;
}

/// A number of bytes. `stdx.fmt.parseByteSize` reads one from text.
///
/// ```zig
/// const limit: stdx.mem.ByteSize = try .of(64, .kib);
/// std.debug.print("{f}\n", .{limit}); // 64KiB
/// ```
pub const ByteSize = struct {
    /// The size in bytes.
    bytes: u64,

    /// Each value is the number of bytes in the unit.
    ///
    /// ```zig
    /// const unit: stdx.mem.ByteSize.Unit = .mib;
    /// ```
    pub const Unit = enum(u64) {
        /// One byte.
        b = 1,
        /// 1000 bytes.
        kb = 1000,
        /// 1024 bytes.
        kib = 1024,
        /// 1000 kB.
        mb = 1000 * 1000,
        /// 1024 KiB.
        mib = 1024 * 1024,
        /// 1000 MB.
        gb = 1000 * 1000 * 1000,
        /// 1024 MiB.
        gib = 1024 * 1024 * 1024,
        /// 1000 GB.
        tb = 1000 * 1000 * 1000 * 1000,
        /// 1024 GiB.
        tib = 1024 * 1024 * 1024 * 1024,
        /// 1000 TB.
        pb = 1000 * 1000 * 1000 * 1000 * 1000,
        /// 1024 TiB.
        pib = 1024 * 1024 * 1024 * 1024 * 1024,
        /// 1000 PB.
        eb = 1000 * 1000 * 1000 * 1000 * 1000 * 1000,
        /// 1024 PiB.
        eib = 1024 * 1024 * 1024 * 1024 * 1024 * 1024,
    };

    /// The size of `count` units.
    ///
    /// ```zig
    /// const size: stdx.mem.ByteSize = try .of(10, .mb);
    /// ```
    ///
    /// Errors:
    /// - `error.Overflow`: the number of bytes does not fit in a `u64`.
    pub fn of(
        /// The number of units.
        count: u64,
        /// The size of one unit.
        unit: Unit,
    ) error{
        /// The number of bytes does not fit in a `u64`.
        Overflow,
    }!ByteSize {
        return .{ .bytes = try std.math.mul(u64, count, @backingInt(unit)) };
    }

    /// A size in bytes that the program knows when it is compiled. It needs no
    /// `try`, because a size that is too large stops the build. Use `of` for a
    /// number from a user.
    ///
    /// ```zig
    /// const header: stdx.mem.ByteSize = .b(512);
    /// ```
    pub fn b(
        /// The number of bytes.
        comptime count: u64,
    ) ByteSize {
        return constant(count, .b);
    }

    /// `count` units of 1000 bytes, as `b` does for bytes.
    ///
    /// ```zig
    /// const size: stdx.mem.ByteSize = .kb(64);
    /// ```
    pub fn kb(
        /// The number of units.
        comptime count: u64,
    ) ByteSize {
        return constant(count, .kb);
    }

    /// `count` units of 1024 bytes.
    ///
    /// ```zig
    /// const size: stdx.mem.ByteSize = .kib(4);
    /// ```
    pub fn kib(
        /// The number of units.
        comptime count: u64,
    ) ByteSize {
        return constant(count, .kib);
    }

    /// `count` units of 1000 kB.
    ///
    /// ```zig
    /// const size: stdx.mem.ByteSize = .mb(10);
    /// ```
    pub fn mb(
        /// The number of units.
        comptime count: u64,
    ) ByteSize {
        return constant(count, .mb);
    }

    /// `count` units of 1024 KiB.
    ///
    /// ```zig
    /// const size: stdx.mem.ByteSize = .mib(1);
    /// ```
    pub fn mib(
        /// The number of units.
        comptime count: u64,
    ) ByteSize {
        return constant(count, .mib);
    }

    /// `count` units of 1000 MB.
    ///
    /// ```zig
    /// const size: stdx.mem.ByteSize = .gb(2);
    /// ```
    pub fn gb(
        /// The number of units.
        comptime count: u64,
    ) ByteSize {
        return constant(count, .gb);
    }

    /// `count` units of 1024 MiB.
    ///
    /// ```zig
    /// const size: stdx.mem.ByteSize = .gib(2);
    /// ```
    pub fn gib(
        /// The number of units.
        comptime count: u64,
    ) ByteSize {
        return constant(count, .gib);
    }

    /// `of` at compile time. A size that does not fit stops the build.
    fn constant(
        /// The number of units.
        comptime count: u64,
        /// The size of one unit.
        comptime unit: Unit,
    ) ByteSize {
        return comptime of(count, unit) catch @compileError("the size does not fit in a u64");
    }

    /// Writes the size with the largest unit that gives a whole number, so that
    /// no byte is lost. `std` has `{B}` and `{Bi}` for a short, rounded form.
    ///
    /// ```zig
    /// try size.format(writer); // or "{f}" in a format string
    /// ```
    ///
    /// A size of 0 is "0B".
    ///
    /// Errors:
    /// - `error.WriteFailed`: `writer` cannot take the text.
    pub fn format(
        /// The size.
        size: ByteSize,
        /// Receives the text.
        writer: *std.Io.Writer,
    ) std.Io.Writer.Error!void {
        const units = std.enums.values(Unit);
        var index = units.len;

        while (index > 0) {
            index -= 1;
            const unit = units[index];
            const unit_len = @backingInt(unit);
            if (size.bytes >= unit_len and size.bytes % unit_len == 0) {
                return writer.print("{d}{s}", .{ size.bytes / unit_len, unitName(unit) });
            }
        }

        return writer.writeAll("0B");
    }

    /// The text of `unit`, with its usual capital letters.
    fn unitName(
        /// The unit.
        unit: Unit,
    ) []const u8 {
        return switch (unit) {
            .b => "B",
            .kb => "kB",
            .kib => "KiB",
            .mb => "MB",
            .mib => "MiB",
            .gb => "GB",
            .gib => "GiB",
            .tb => "TB",
            .tib => "TiB",
            .pb => "PB",
            .pib => "PiB",
            .eb => "EB",
            .eib => "EiB",
        };
    }
};
